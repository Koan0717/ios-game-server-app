//go:build windows

package api

import (
	"syscall"
	"unsafe"
)

type memoryStatusEx struct {
	dwLength                uint32
	dwMemoryLoad            uint32
	ullTotalPhys            uint64
	ullAvailPhys            uint64
	ullTotalPageFile        uint64
	ullAvailPageFile        uint64
	ullTotalVirtual         uint64
	ullAvailVirtual         uint64
	ullAvailExtendedVirtual uint64
}

func readHostMemoryMb() (int64, int64) {
	kernel32 := syscall.NewLazyDLL("kernel32.dll")
	proc := kernel32.NewProc("GlobalMemoryStatusEx")
	var stat memoryStatusEx
	stat.dwLength = uint32(unsafe.Sizeof(stat))
	r1, _, _ := proc.Call(uintptr(unsafe.Pointer(&stat)))
	if r1 == 0 {
		return 0, 0
	}
	return int64(stat.ullTotalPhys / (1024 * 1024)), int64(stat.ullAvailPhys / (1024 * 1024))
}
