## Single-precision square root for the runtime SBR and stereo filters.

when defined(bl808m0) or defined(bl808d0):
  func root32*(x: float32): float32 {.inline.} =
    # The bare-metal libc fallback iterates divisions and loses accuracy
    # for small energies. Both decoder cores have the single-precision FPU.
    {.emit: ["asm (\"fsqrt.s %0, %1\" : \"=f\"(", result, ") : \"f\"(", x, "));"].}
else:
  import std/math

  func root32*(x: float32): float32 {.inline.} = sqrt(x)
