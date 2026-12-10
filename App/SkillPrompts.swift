// Explore › Skills › "Copy AI skill": a skill as instructions for an AI that can run code on someone's computer
// (Claude, ChatGPT, Codex, Cursor…), so it does the same job there with free tools: a remade copy beside the original,
// like the app makes. The steps don't change per person.
import Foundation

extension Skill {
  var aiPrompt: String {
    switch self {
    case .voiceEnhance: Self.voicePrompt
    case .removeBackground: Self.backgroundPrompt
    }
  }

  /// What both skills ask of the AI: keep the originals, run it locally, check the result.
  private static func rules(suffix: String, ask: String) -> String {
    """
    Ground rules:
    - Never change or overwrite my original files. Write each result as a new file next to the original, named \
    "<original name>-\(suffix)" with the same extension (a .mov stays a .mov, a .wav stays a .wav, a photo becomes a .jpg).
    - Do the work on my computer with the free tools below. If you can run commands (a terminal, code execution), \
    run them yourself and check each step. If you can't, give me the exact commands to paste into Terminal \
    (macOS/Linux) or PowerShell (Windows), one step at a time, and wait for me to tell you what happened.
    - Before you start, ask me which file or files to use, and \(ask), if I haven't said.
    - If a tool is missing, install it (or tell me how): ffmpeg (macOS: `brew install ffmpeg`; Windows: \
    `winget install ffmpeg`; Linux: the package manager) and Python 3.10 or newer. Put the Python packages in a \
    virtual environment (`python3 -m venv .venv`, then `source .venv/bin/activate`, or `.venv\\Scripts\\activate` \
    on Windows).
    - When you're done, check that each new file plays, is as long as its original (within a tenth of a second) and \
    still has its picture and sound, then tell me where it is.
    """
  }

  private static let voicePrompt = """
    You're going to do VidAgent's "Voice Enhance" skill for me: turn down background noise (hum, wind, traffic, room \
    echo) so the voice in my video or recording comes through clearly, without changing the picture.

    \(rules(suffix: "voice", ask: "how much cleanup I want (75% if I don't mind: 100% is full cleanup, lower keeps more of the original sound; 50–80% usually sounds most natural)"))

    How to do it, with DeepFilterNet 3 (a free, open-source speech enhancement model):
    1. Use Python 3.11 for this (DeepFilterNet needs PyTorch 2.1, which has no builds for newer Python; \
    `uv venv --python 3.11 .venv` or pyenv gets it), then install these exact versions, since newer PyTorch breaks it:
       `pip install "torch==2.1.2" "torchaudio==2.1.2" "numpy<2" deepfilternet soundfile`
    2. Take the sound out at 48 kHz mono, which is what the model expects:
       `ffmpeg -y -i "INPUT" -vn -ac 1 -ar 48000 voice.wav`
    3. Clean it, then blend it with the original at the chosen strength S (0.75 = 75%), in Python:
    ```python
    import soundfile as sf
    from df.enhance import enhance, init_df, load_audio, save_audio
    S = 0.75
    model, df_state, _ = init_df()                       # downloads the model the first time
    audio, _ = load_audio("voice.wav", sr=df_state.sr())
    clean = enhance(model, df_state, audio)              # same length as the input, its delay already removed
    save_audio("clean.wav", clean, df_state.sr())
    a, sr = sf.read("voice.wav"); c, _ = sf.read("clean.wav")
    n = min(len(a), len(c))
    sf.write("enhanced.wav", (1 - S) * a[:n] + S * c[:n], sr)
    ```
    4. Put it back:
       - A video: copy the picture exactly and use the new sound (keep the original's extension):
         `ffmpeg -y -i "INPUT" -i enhanced.wav -map 0:v:0 -map 1:a:0 -c:v copy -c:a aac -b:a 256k -shortest "INPUT-voice.mov"`
       - A voice recording: enhanced.wav is the result; rename it to "<original name>-voice.wav".
    5. Delete voice.wav, clean.wav and enhanced.wav afterwards.

    Good to know: it's made for speech. Music or sound effects already mixed into the recording can get quieter too; \
    if that happens, use a lower strength. For several files, repeat steps 2–4 for each one.
    """

  private static let backgroundPrompt = """
    You're going to do VidAgent's "Remove background" skill for me: keep the person in my video or photo, replace \
    everything behind them, and keep the original sound.

    \(rules(suffix: "cutout", ask: "what to put behind the person: a solid color (a hex code like #2F6BFF), a soft blur of the original scene, a two-color gradient, or a photo I give you"))

    For a video, with RobustVideoMatting (a free, open-source model made for people in video):
    1. Install: `pip install torch torchvision av tqdm pims`
    2. Separate the person (their picture, and a mask of where they are, as numbered PNG frames: the current PyAV \
    can't write this model's video files), in Python:
    ```python
    import torch
    device = "cuda" if torch.cuda.is_available() else "mps" if torch.backends.mps.is_available() else "cpu"
    model = torch.hub.load("PeterL1n/RobustVideoMatting", "mobilenetv3", trust_repo=True).eval().to(device)
    convert_video = torch.hub.load("PeterL1n/RobustVideoMatting", "converter", trust_repo=True)
    convert_video(model, input_source="INPUT", output_type="png_sequence", output_foreground="fgr",
                  output_alpha="pha", downsample_ratio=None, seq_chunk=12, device=device)
    ```
       If "mps" fails, use "cpu": slower, but it works.
    3. Read the video's size, frame rate and length:
       `ffprobe -v error -select_streams v:0 -show_entries stream=width,height,r_frame_rate -show_entries format=duration -of csv=p=0 "INPUT"`
       Then put the person over the new background and keep the original sound (W, H, FPS and DUR are those numbers; \
    use the frame rate exactly as ffprobe prints it, like 30000/1001; keep the original's extension):
       - Solid color:
         `ffmpeg -y -f lavfi -i color=c=0x2F6BFF:s=WxH:r=FPS:d=DUR -framerate FPS -i fgr/%04d.png -framerate FPS -i pha/%04d.png -i "INPUT" -filter_complex "[2:v]format=gray[m];[1:v][m]alphamerge[p];[0:v][p]overlay=shortest=1,format=yuv420p[v]" -map "[v]" -map "3:a?" -c:v libx264 -crf 16 -preset slow -c:a copy "INPUT-cutout.mov"`
       - Blur: the same, but the first input is the original (`-i "INPUT"`) and the filter starts with \
    `[0:v]gblur=sigma=30[b];`, then overlays the person on `[b]` instead of `[0:v]`.
       - Gradient (top color to bottom color): the first input is \
    `-f lavfi -i "color=s=WxH:r=FPS:d=DUR,format=rgb24,geq=r='lerp(255,123,Y/H)':g='lerp(122,92,Y/H)':b='lerp(89,255,Y/H)'"` \
    (each lerp goes from the top color's red, green or blue value to the bottom color's; these are #FF7A59 to #7B5CFF).
       - Photo: the first input is `-loop 1 -t DUR -i "PHOTO"` and the filter starts with \
    `[0:v]scale=W:H:force_original_aspect_ratio=increase,crop=W:H,fps=FPS[b];`, then overlays the person on `[b]`.
    4. Delete the fgr and pha folders afterwards.

    For a photo: `pip install "rembg[cli]"`, then `rembg i "INPUT" person.png` cuts the person out on a transparent \
    background. Put person.png over the new background at the photo's size (Pillow in Python, or ffmpeg's overlay as \
    above) and save it as "<original name>-cutout.jpg".

    Good to know: it works best when the person is clearly visible and in focus; hair and fast motion can have soft \
    edges. For several files, repeat for each one.
    """
}
