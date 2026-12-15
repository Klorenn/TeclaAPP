/* Compiles hidapi's backend for this system, unchanged, from upstream/:
   - Windows: windows/hid.c, which includes hidapi_descriptor_reconstruct.c itself
     (HIDAPI_CMAKE_V0_BUILD is not defined) and loads hid.dll and cfgmgr32.dll at run time.
   - Linux: linux/hid.c (hidraw), which needs libudev.
   - Apple systems: nothing (Tecla uses IOKit there). */
#include "CHidapi.h"

#if defined(_WIN32)
#include "upstream/windows/hid.c"

/* Tecla's addition (not hidapi's): the HID device interfaces present now, from the
   configuration manager only, as hid_enumerate's first step does (windows/hid.c, hid_enumerate)
   but without opening any device or asking it for its strings. It uses the functions hidapi
   resolved from hid.dll and cfgmgr32.dll in hid_init, in this same translation unit:
   - HidD_GetHidGuid(LPGUID): the HID interface class GUID {4D1E55B2-F16F-11CF-88CB-001111000030};
   - CONFIGRET CM_Get_Device_Interface_List_SizeW(PULONG pulLen, LPGUID InterfaceClassGuid,
     DEVINSTID_W pDeviceID, ULONG ulFlags);
   - CONFIGRET CM_Get_Device_Interface_ListW(LPGUID InterfaceClassGuid, DEVINSTID_W pDeviceID,
     PZZWSTR Buffer, ULONG BufferLen, ULONG ulFlags);
   with CM_GET_DEVICE_INTERFACE_LIST_PRESENT. Returns a double-NUL-terminated list of
   NUL-terminated UTF-16 paths to free with tecla_hid_free, or NULL (hidapi not started, a
   failure, or the list changed twice in a row: CR_BUFFER_SMALL is retried once). */
wchar_t *tecla_hid_interface_list(void)
{
	GUID interface_class_guid;
	int attempt;

	if (!hidapi_initialized)
		return NULL;
	HidD_GetHidGuid(&interface_class_guid);
	for (attempt = 0; attempt < 2; attempt++) {
		ULONG len = 0;
		wchar_t *list;
		CONFIGRET cr = CM_Get_Device_Interface_List_SizeW(&len, &interface_class_guid, NULL,
		                                                  CM_GET_DEVICE_INTERFACE_LIST_PRESENT);
		if (cr != CR_SUCCESS || len == 0)
			return NULL;
		list = (wchar_t *)calloc(len, sizeof(wchar_t));
		if (list == NULL)
			return NULL;
		cr = CM_Get_Device_Interface_ListW(&interface_class_guid, NULL, list, len,
		                                   CM_GET_DEVICE_INTERFACE_LIST_PRESENT);
		if (cr == CR_SUCCESS)
			return list;
		free(list);
		if (cr != CR_BUFFER_SMALL)
			return NULL;
	}
	return NULL;
}

void tecla_hid_free(void *pointer)
{
	free(pointer);
}

/* Tecla's addition: what hid_enumerate(0, 0) builds for one HID interface `path` of
   tecla_hid_interface_list (windows/hid.c, hid_enumerate's loop), one interface per call so the
   caller can let other hidapi calls in between: open_device(path, FALSE) (no access rights,
   shared), HidD_GetAttributes, and, unless its VID:PID is one of the `skip_count` pairs in `skip`
   (vid, pid, vid, pid…), hid_internal_get_device_info (attributes, preparsed data, bus type from
   the configuration manager, and the device's strings); then CloseHandle. Returns a one-entry
   list to free with hid_free_enumeration, or NULL (skipped, gone, or failed). Does not touch
   hidapi's global error string. */
struct hid_device_info *tecla_hid_device_info(const wchar_t *path, const unsigned short *skip, int skip_count)
{
	struct hid_device_info *info = NULL;
	HIDD_ATTRIBUTES attrib;
	HANDLE device_handle;
	int i;

	if (!hidapi_initialized)
		return NULL;
	device_handle = open_device(path, FALSE);
	if (device_handle == INVALID_HANDLE_VALUE)
		return NULL;
	attrib.Size = sizeof(HIDD_ATTRIBUTES);
	if (HidD_GetAttributes(device_handle, &attrib)) {
		int skipped = 0;
		for (i = 0; i < skip_count; i++) {
			if (attrib.VendorID == skip[2 * i] && attrib.ProductID == skip[2 * i + 1])
				skipped = 1;
		}
		if (!skipped)
			info = hid_internal_get_device_info(path, device_handle);
	}
	CloseHandle(device_handle);
	return info;
}

/* Tecla's addition: call before hid_close after a failed hid_write. hid_write gives up after
   write_timeout_ms with WriteFile still pending on dev->write_ol, and hid_close's CancelIo only
   cancels I/O started by the calling thread (hid_write may have run on another thread), then
   frees dev, which holds write_ol. Here:
   - BOOL CancelIoEx(HANDLE hFile, LPOVERLAPPED lpOverlapped) cancels that request from any
     thread; FALSE with GetLastError() == ERROR_NOT_FOUND: nothing was pending.
   - DWORD WaitForSingleObject(HANDLE hHandle, DWORD dwMilliseconds) on write_ol.hEvent (the
     event hid_write waits on; auto-reset and not consumed after a timeout), at most 2 s.
   - BOOL GetOverlappedResult(HANDLE, LPOVERLAPPED, LPDWORD, BOOL bWait = FALSE) collects it.
   Returns 1 when nothing is pending any more (hid_close is then safe), 0 when the request is
   still pending after 2 s: the caller must then never call hid_close (leak the device), since
   the request may still write into dev->write_ol and read the write buffer. */
int tecla_hid_cancel_write(hid_device *dev)
{
	DWORD transferred = 0;

	if (!CancelIoEx(dev->device_handle, &dev->write_ol) && GetLastError() == ERROR_NOT_FOUND)
		return 1;
	if (WaitForSingleObject(dev->write_ol.hEvent, 2000) != WAIT_OBJECT_0)
		return 0;
	GetOverlappedResult(dev->device_handle, &dev->write_ol, &transferred, FALSE);
	return 1;
}
#elif defined(__linux__)
#include "upstream/linux/hid.c"
#endif
