These fixtures hold the first ten frames of synthetic two-second test tones.
The `.pcm` references are stereo signed 16-bit little-endian samples.

- `lc.aac` is FFmpeg AAC-LC at 128 kbit/s and 44.1 kHz, using a 997 Hz tone.
  The reference was decoded by FFmpeg.
- `eld512.loas` and `eld480.loas` use FDK AAC 2.0.3 with object type 39,
  LOAS transport, and SBR disabled. The source has a 997 Hz left tone and
  a 1617 Hz right tone at 48 kHz. FDK AAC decoded the references.
