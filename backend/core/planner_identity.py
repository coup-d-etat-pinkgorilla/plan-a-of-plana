"""Read-only launcher ancestry. Native identities stay private and never enter wire data."""
import ctypes
from ctypes import wintypes
import os

class LauncherIdentity:
    def __init__(self, pid, parent, created):
        self._created = created
        self._ancestors = {}
        child = pid
        child_time = created(child)
        for _ in range(8):
            ancestor = parent(child)
            if not ancestor or ancestor == child or ancestor in self._ancestors or child_time is None: break
            stamp = created(ancestor)
            if stamp is None or stamp > child_time: break
            self._ancestors[ancestor] = stamp
            child, child_time = ancestor, stamp

    def matches(self, pid):
        expected = self._ancestors.get(pid)
        return expected is not None and self._created(pid) == expected


def native_launcher_identity():
    # Toolhelp exposes process metadata, not process memory. Only ancestor
    # creation times are queried; executable/path buffers are never exported.
    try:
        kernel = ctypes.WinDLL('kernel32', use_last_error=True)
        handle = ctypes.c_void_p
        class Entry(ctypes.Structure):
            _fields_ = [('size',wintypes.DWORD),('usage',wintypes.DWORD),('pid',wintypes.DWORD),
                ('heap',ctypes.c_size_t),('module',wintypes.DWORD),('threads',wintypes.DWORD),
                ('parent',wintypes.DWORD),('priority',wintypes.LONG),('flags',wintypes.DWORD),
                ('exe',wintypes.WCHAR*260)]
        kernel.CreateToolhelp32Snapshot.argtypes = [wintypes.DWORD,wintypes.DWORD]
        kernel.CreateToolhelp32Snapshot.restype = handle
        for name in ('Process32FirstW','Process32NextW'):
            fn = getattr(kernel,name);fn.argtypes=[handle,ctypes.POINTER(Entry)];fn.restype=wintypes.BOOL
        kernel.OpenProcess.argtypes=[wintypes.DWORD,wintypes.BOOL,wintypes.DWORD];kernel.OpenProcess.restype=handle
        kernel.GetProcessTimes.argtypes=[handle]+[ctypes.POINTER(wintypes.FILETIME)]*4;kernel.GetProcessTimes.restype=wintypes.BOOL
        kernel.CloseHandle.argtypes=[handle];kernel.CloseHandle.restype=wintypes.BOOL
        snapshot=kernel.CreateToolhelp32Snapshot(2,0)
        if not snapshot or snapshot == ctypes.c_void_p(-1).value: return None
        parents={}
        try:
            entry=Entry();entry.size=ctypes.sizeof(entry)
            found=kernel.Process32FirstW(snapshot,ctypes.byref(entry))
            while found:
                parents[int(entry.pid)]=int(entry.parent)
                found=kernel.Process32NextW(snapshot,ctypes.byref(entry))
        finally: kernel.CloseHandle(snapshot)
        def created(pid):
            process=kernel.OpenProcess(0x1000,False,pid)
            if not process: return None
            try:
                times=[wintypes.FILETIME() for _ in range(4)]
                if not kernel.GetProcessTimes(process,*(ctypes.byref(t) for t in times)): return None
                return (int(times[0].dwHighDateTime)<<32)|int(times[0].dwLowDateTime)
            finally: kernel.CloseHandle(process)
        return LauncherIdentity(os.getpid(),parents.get,created)
    except (OSError,AttributeError,TypeError,ValueError): return None
