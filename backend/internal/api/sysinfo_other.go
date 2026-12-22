//go:build !linux && !windows

package api

func readHostMemoryMb() (int64, int64) {
	return 0, 0
}
