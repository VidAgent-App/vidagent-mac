"""Rebuilds the edge model that background removal downloads (EdgeMatte.mlmodelc) from Matting Anything 2's published
files, and prints the file list App/EdgeMatteModels.swift pins (each file's size and SHA-256, and the revision).

The edge model is the MEMatte part of Matting Anything 2 (`mam2_matter.pth`, 29 million numbers). It takes a frame and
a three-way map of it (1 where the subject surely is, 0 where it surely isn't, 128/255 in a band along its edge) and
returns the cut-out's alpha. Core ML can't express MEMatte's token routing (which tokens get full attention depends on
the picture), so `StaticMatter` below (MEMatte's ViT forward pass, MIT License) does the same sums with fixed shapes. Each Core ML model has one fixed input
size, so the file holds one function per frame shape (`EdgeMatte.shapes` in the core package), all sharing one copy of
the weights.

Needs macOS with Xcode (for `coremlcompiler`), and Python 3.10 or later with Matting Anything 2's requirements and
coremltools 9:

    git clone https://github.com/ChenyiZhang007/Matting-Anything-2 mam2
    git -C mam2 checkout 6b60ac0280fa0607df13509f5bd78e9d005f787c
    uv venv && uv pip install -e ./mam2 coremltools==9.0
    .venv/bin/python scripts/convert-edge-matte.py --mam2 mam2 --out build/edge-matte

It downloads `mam2_matter.pth` from Hugging Face at the pinned revision (or takes `--checkpoint`) and checks its
SHA-256. The result is `<out>/EdgeMatte.mlmodelc`, the folder to publish under
`https://vidagent.app/smart-matting/<first 7 of the revision>/`. A rebuild with other versions of torch or coremltools
can differ byte for byte: paste the printed list into App/EdgeMatteModels.swift whenever the files change.
"""
import argparse
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile

import numpy as np
import torch
from torch import nn

REPO = "Chenyi007/Matting-Anything-2"
REVISION = "0e0a8d0d9034b00c4baca88f1a0bb1397e724905"
CHECKPOINT = "mam2_matter.pth"
CHECKPOINT_SHA256 = "538cf871933dd0663a6bc28a4bec9b870cc2de909c7431b857b72ce427e82a09"
NAME = "EdgeMatte"
# (width, height): 16:9 and 4:3 frames either way up, 1024 on the long side. Keep in step with `EdgeMatte.shapes`.
SHAPES = [(1024, 576), (576, 1024), (1024, 768), (768, 1024)]
# What the site serves: a compiled bundle's own files only.
TOP, FOLDER, FILE = re.compile(r"^[A-Za-z0-9_-]+\.mlmodelc$"), re.compile(r"^[A-Za-z0-9_-]+$"), re.compile(r"^[A-Za-z0-9_-]+\.(bin|json|mil)$")


def function_name(w, h):
    return f"w{w}_h{h}"


def load_matter(mam2, checkpoint):
    sys.path.insert(0, mam2)
    from omegaconf import OmegaConf
    from mam2.config import load_config
    from mam2.models.build import build_matter
    cfg = load_config(os.path.join(mam2, "configs/inference.yaml"), ["runtime.device=cpu", "runtime.precision=float32"])
    OmegaConf.resolve(cfg)
    return build_matter(cfg.matter, checkpoint, torch.device("cpu")).eval()


class StaticMatter(nn.Module):
    """MEMatte's forward pass with fixed shapes. Its routed blocks pick, per frame, which tokens get full attention,
    gather them and scatter the result back. Here every token goes through both paths: the full-attention path lets a
    token look only at the tokens the router picked (a key mask), and the router's pick chooses which path's answer each
    token keeps. For the picked tokens that is the routed version's arithmetic; the others take the light path as
    before. Input size fixed at construction (multiples of 32)."""

    def __init__(self, matter, height, width):
        super().__init__()
        assert height % 32 == 0 and width % 32 == 0
        self.m = matter
        vit = matter.backbone
        from mam2.models.mematte.utils import get_abs_pos
        with torch.no_grad():
            pos = get_abs_pos(vit.pos_embed, vit.pretrain_use_cls_token, (height // 16, width // 16))
        self.register_buffer("pos", pos.detach().clone(), persistent=False)

    def _attention(self, attn, x, keep):
        B, H, W, C = x.shape
        N = H * W
        qkv = attn.qkv(x).reshape(B, N, 3, attn.num_heads, -1).permute(2, 0, 3, 1, 4)
        q, k, v = qkv[0], qkv[1], qkv[2]
        a = (q * attn.scale) @ k.transpose(-2, -1)
        a = a + (1.0 - keep.reshape(B, 1, 1, N)) * -1e4
        a = a.softmax(dim=-1)
        return attn.proj((a @ v).permute(0, 2, 1, 3).reshape(B, H, W, C))

    def _block(self, blk, x, keep):
        k4 = keep.reshape(*x.shape[:3], 1)
        x = x + k4 * self._attention(blk.attn, blk.norm1(x), keep) + (1.0 - k4) * blk.efficient_block(x)
        x = x + blk.mlp_forward(x)
        if blk.use_residual_block:
            x = blk.residual(x.permute(0, 3, 1, 2)).permute(0, 2, 3, 1)
        return x

    def forward(self, image, trimap):
        """image (1, 3, H, W) in 0...1, trimap (1, 1, H, W) in {0, 128/255, 1}; returns alpha (1, 1, H, W)."""
        m, vit = self.m, self.m.backbone
        inputs = torch.cat(((image - m.pixel_mean) / m.pixel_std, trimap), dim=1)
        x = vit.patch_embed(inputs) + self.pos
        B, H, W, C = x.shape
        prev = torch.ones(B, H * W, 1, dtype=x.dtype, device=x.device)
        count = 0
        for i, blk in enumerate(vit.blocks):
            if i in vit.window_block_indexes or i == 0:
                x = blk(x, policy=None)
                continue
            score = vit.routers[count](x.reshape(B, -1, C), prev).reshape(B, -1, 2)
            count += 1
            x = self._block(blk, x, (score[..., 0] > score[..., 1]).to(x.dtype).unsqueeze(-1))
        return m.decoder(x.permute(0, 3, 1, 2), inputs)["phas"].clamp(0, 1)


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(4 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def sample(h, w):
    """A made-up frame and three-way map to trace with and to check the conversion on."""
    g = torch.Generator().manual_seed(0)
    image = torch.rand(1, 3, h, w, generator=g)
    trimap = torch.zeros(1, 1, h, w)
    trimap[..., h // 5: 4 * h // 5, w // 4: 3 * w // 4] = 128 / 255
    trimap[..., h // 3: 2 * h // 3, w // 3: 2 * w // 3] = 1.0
    return image, trimap


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--mam2", required=True, help="a clone of Matting Anything 2's code at the pinned commit")
    ap.add_argument("--checkpoint", help=f"{CHECKPOINT}, if already downloaded")
    ap.add_argument("--out", required=True, help="the folder to write EdgeMatte.mlmodelc into")
    a = ap.parse_args()
    import coremltools as ct

    checkpoint = a.checkpoint
    if not checkpoint:
        from huggingface_hub import hf_hub_download
        checkpoint = hf_hub_download(REPO, CHECKPOINT, revision=REVISION)
    if sha256(checkpoint) != CHECKPOINT_SHA256:
        sys.exit(f"{checkpoint} isn't the pinned {CHECKPOINT} (SHA-256 {CHECKPOINT_SHA256})")
    matter = load_matter(os.path.abspath(a.mam2), checkpoint)

    os.makedirs(a.out, exist_ok=True)
    work = tempfile.mkdtemp(prefix="edge-matte-")
    try:
        desc = ct.utils.MultiFunctionDescriptor()
        for w, h in SHAPES:
            net = StaticMatter(matter, h, w).eval()
            image, trimap = sample(h, w)
            with torch.no_grad():
                traced = torch.jit.trace(net, (image, trimap))
            ml = ct.convert(traced, inputs=[ct.TensorType("image", shape=image.shape), ct.TensorType("trimap", shape=trimap.shape)],
                            outputs=[ct.TensorType("alpha")], convert_to="mlprogram", compute_precision=ct.precision.FLOAT16,
                            minimum_deployment_target=ct.target.macOS15)
            one = os.path.join(work, f"{function_name(w, h)}.mlpackage")
            ml.save(one)
            desc.add_function(one, src_function_name="main", target_function_name=function_name(w, h))
            print(f"converted {w}x{h}", flush=True)
        desc.default_function_name = function_name(*SHAPES[0])
        package = os.path.join(work, f"{NAME}.mlpackage")
        ct.utils.save_multifunction(desc, package)

        # each function against PyTorch, on the GPU as the app runs it
        for w, h in SHAPES:
            net = StaticMatter(matter, h, w).eval()
            image, trimap = sample(h, w)
            with torch.no_grad():
                ref = net(image, trimap).numpy()
            m = ct.models.MLModel(package, compute_units=ct.ComputeUnit.CPU_AND_GPU, function_name=function_name(w, h))
            got = m.predict({"image": image.numpy(), "trimap": trimap.numpy()})["alpha"]
            print(f"  {w}x{h}: mean difference from PyTorch {float(np.abs(got - ref).mean()) * 255:.3f} of 255", flush=True)

        compiled = os.path.join(a.out, f"{NAME}.mlmodelc")
        shutil.rmtree(compiled, ignore_errors=True)
        subprocess.run(["xcrun", "coremlcompiler", "compile", package, a.out], check=True, stdout=subprocess.DEVNULL)
    finally:
        shutil.rmtree(work, ignore_errors=True)

    files = []
    for d, dirs, names in os.walk(compiled):
        dirs[:] = sorted(x for x in dirs if not x.startswith("._"))
        for n in sorted(names):
            if n.startswith("._") or n == ".DS_Store":       # (what macOS leaves beside files on some drives)
                continue
            p = os.path.join(d, n)
            rel = os.path.relpath(p, a.out)
            parts = rel.split(os.sep)
            if not (TOP.match(parts[0]) and all(FOLDER.match(x) for x in parts[1:-1]) and FILE.match(parts[-1])):
                sys.exit(f"{rel}: not a name the site serves (folders of letters, digits, _ and -; files ending .bin, .json or .mil)")
            files.append((rel.replace(os.sep, "/"), os.path.getsize(p), sha256(p)))
    files.sort()
    manifest = "".join(f"{p} {n} {s}\n" for p, n, s in files)
    revision = hashlib.sha256(manifest.encode()).hexdigest()
    print(f"\n{compiled}: {sum(n for _, n, _ in files) / 1e6:.1f} MB")
    print(f"publish under https://vidagent.app/smart-matting/{revision[:7]}/\n")
    print(f'  static let revision = "{revision}"')
    print("  static let files: [File] = [")
    for p, n, s in files:
        print(f'    File(path: "{p}", bytes: {n}, sha256: "{s}"),')
    print("  ]")


if __name__ == "__main__":
    main()
