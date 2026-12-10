// Speed on a sound: one panel, no tabs and no "Duration before → after" line. Change audio pitch is a
// circle option at its top right, the ruler (0.1x · 1x · 2x · 5x · 10x · 100x) under it, and "Speed" with ✓ at its foot.
// Letting go of the ruler plays the sound from its start, so the new speed is heard at once. The block gets shorter or
// longer from its start and nothing else on the lane moves (sounds don't push each other); its label reads a speed icon
// and "2.0x" before its name. No curves or velocity effects: they're a picture's. A built-in sound effect has no speed
// (it's saved by its moment, audio.sounds), so its Speed is greyed.
import SwiftUI
import VideoAgentCore
