/* The hidapi API for Swift (`import CHidapi`), on Linux and Windows. The sources are
   compiled by hidapi_shim.c; on Apple systems nothing is compiled or linked. */
#ifndef CHIDAPI_H
#define CHIDAPI_H

#if defined(_WIN32) && !defined(HID_API_NO_EXPORT_DEFINE)
/* A static build: no __declspec(dllexport), as hidapi's CMake does for static libraries. */
#define HID_API_NO_EXPORT_DEFINE
#endif

#include "../upstream/hidapi/hidapi.h"

#endif
