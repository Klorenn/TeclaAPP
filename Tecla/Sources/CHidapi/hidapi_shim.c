/* Compiles hidapi's backend for this system, unchanged, from upstream/:
   - Windows: windows/hid.c, which includes hidapi_descriptor_reconstruct.c itself
     (HIDAPI_CMAKE_V0_BUILD is not defined) and loads hid.dll and cfgmgr32.dll at run time.
   - Linux: linux/hid.c (hidraw), which needs libudev.
   - Apple systems: nothing (Tecla uses IOKit there). */
#include "CHidapi.h"

#if defined(_WIN32)
#include "upstream/windows/hid.c"
#elif defined(__linux__)
#include "upstream/linux/hid.c"
#endif
