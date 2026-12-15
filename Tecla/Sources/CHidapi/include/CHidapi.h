/* The hidapi API for Swift (`import CHidapi`), on Linux and Windows. The sources are
   compiled by hidapi_shim.c; on Apple systems nothing is compiled or linked. */
#ifndef CHIDAPI_H
#define CHIDAPI_H

#if defined(_WIN32) && !defined(HID_API_NO_EXPORT_DEFINE)
/* A static build: no __declspec(dllexport), as hidapi's CMake does for static libraries. */
#define HID_API_NO_EXPORT_DEFINE
#endif

#include "../upstream/hidapi/hidapi.h"

#if defined(_WIN32)
/* Tecla's additions, in hidapi_shim.c: the HID device interfaces present now, read from the
   configuration manager without talking to any device, and the cancel of a pending write. */
wchar_t *tecla_hid_interface_list(void);
void tecla_hid_free(void *pointer);
/* After a failed hid_write: 1 if no write is pending any more (hid_close is safe), 0 if one
   still is after 2 s (never call hid_close then). */
int tecla_hid_cancel_write(hid_device *dev);
#endif

#endif
