module runtime

#define PSAPI_VERSION 2
#include <windows.h>
#include <psapi.h>

// C.PROCESS_MEMORY_COUNTERS and C.K32GetProcessMemoryInfo are declared once, in builtin
// (vlib/builtin/process_memory_guard.c.v); redeclaring them here is a checker error.

// used_memory retrieves the current process memory pressure.
// Prefer PagefileUsage on Windows because it tracks committed private memory,
// which is the pressure reported before Windows exhausts its pagefile/commit.
pub fn used_memory() !u64 {
	mut pmc := C.PROCESS_MEMORY_COUNTERS{}
	pmc.cb = u32(sizeof(pmc))
	if C.K32GetProcessMemoryInfo(C.GetCurrentProcess(), &pmc, pmc.cb) {
		if pmc.PagefileUsage > 0 {
			return u64(pmc.PagefileUsage)
		}
		return u64(pmc.WorkingSetSize)
	}
	return error('used_memory: K32GetProcessMemoryInfo failed')
}
