These fixtures hold the first frames of synthetic test tones. The `.pcm`
references are stereo signed 16-bit little-endian samples for the ten-frame
AAC-LC and AAC-ELD fixtures.

- `lc.aac` is FFmpeg AAC-LC at 128 kbit/s and 44.1 kHz, using a 997 Hz tone.
  The reference was decoded by FFmpeg.
- `eld512.loas` and `eld480.loas` use FDK AAC 2.0.3 with object type 39,
  LOAS transport, and SBR disabled. The source has a 997 Hz left tone and
  a 1617 Hz right tone at 48 kHz. FDK AAC decoded the references.
- `he_aac1.{adts,loas}` and `he_aac2.{adts,loas}` hold eight frames each.
  FDK AAC 2.0.3 encoded 0.45 s of stereo 48 kHz PCM as HE-AAC v1
  (object type 5, 48 kbit/s) and v2 (object type 29, 32 kbit/s). The PCM sums
  997, 13711 and 15361 Hz on the left with peak amplitudes 0.19, 0.10 and
  0.04, and 1801, 11239 and 14101 Hz on the right with amplitudes 0.14, 0.08
  and 0.06. ADTS uses implicit extension signaling and LOAS uses explicit
  hierarchical signaling with AudioMuxVersion 0.
  FFmpeg 9.1 decoded the stereo 48 kHz references. Each HE-AAC `.pcm` file
  holds the fifth 2048-sample frame. The test checks output shape on all
  eight frames and compares both channels to the reference on frame five.
