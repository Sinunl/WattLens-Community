// Only the SMART health page. Do not issue passthrough or maintenance commands.
#include "NVMe.h"
#include <IOKit/IOKitLib.h>
#include <IOKit/storage/nvme/NVMeSMARTLibExternal.h>
#include <string.h>

_Static_assert(sizeof(NVMeSMARTData) == 512, "unexpected SMART page size");
int32_t WLReadSMART(io_service_t service, uint8_t *bytes) {
    IOCFPlugInInterface **plugin = NULL;
    IONVMeSMARTInterface **reader = NULL;
    SInt32 score = 0;
    IOReturn result = IOCreatePlugInInterfaceForService(service, kIONVMeSMARTUserClientTypeID,
                                                         kIOCFPlugInInterfaceID, &plugin, &score);
    if (result != kIOReturnSuccess || !plugin) return kIOReturnUnsupported;
    HRESULT hr = (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIONVMeSMARTInterfaceID), (LPVOID *)&reader);
    if (hr == S_OK && reader) {
        NVMeSMARTData log = {0};
        result = (*reader)->SMARTReadData(reader, &log);
        if (result == kIOReturnSuccess) memcpy(bytes, &log, sizeof(log));
        (*reader)->Release(reader);
    } else {
        result = kIOReturnUnsupported;
    }
    IODestroyPlugInInterface(plugin);
    return result;
}
