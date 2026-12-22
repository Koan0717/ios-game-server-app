package api

import (
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
)

// HostSystemInfo describes hardware capacity and detected Java runtimes on this host.
type HostSystemInfo struct {
	OS            string   `json:"os"`
	Arch          string   `json:"arch"`
	CPUCores      int      `json:"cpuCores"`
	TotalMemoryMb int64    `json:"totalMemoryMb"`
	FreeMemoryMb  int64    `json:"freeMemoryMb"`
	DetectedJavas []string `json:"detectedJavas"`
	RuntimeMode   string   `json:"runtimeMode"`
}

func collectHostSystemInfo(runtimeMode string) HostSystemInfo {
	totalMb, freeMb := readHostMemoryMb()
	return HostSystemInfo{
		OS:            runtime.GOOS,
		Arch:          runtime.GOARCH,
		CPUCores:      runtime.NumCPU(),
		TotalMemoryMb: totalMb,
		FreeMemoryMb:  freeMb,
		DetectedJavas: detectJavaInstallations(),
		RuntimeMode:   runtimeMode,
	}
}

func detectJavaInstallations() []string {
	found := make([]string, 0, 4)
	seen := make(map[string]struct{})
	add := func(label string) {
		label = strings.TrimSpace(label)
		if label == "" {
			return
		}
		if _, ok := seen[label]; !ok {
			seen[label] = struct{}{}
			found = append(found, label)
		}
	}

	if path, err := exec.LookPath("java"); err == nil {
		out, _ := exec.Command(path, "-version").CombinedOutput()
		firstLine := strings.TrimSpace(strings.Split(string(out), "\n")[0])
		if firstLine != "" {
			add(firstLine + " (" + path + ")")
		} else {
			add(path)
		}
	}

	var roots []string
	if runtime.GOOS == "windows" {
		roots = []string{
			`C:\Program Files\Eclipse Adoptium`,
			`C:\Program Files\Java`,
			`C:\Program Files\Microsoft`,
			`C:\Program Files\Zulu`,
		}
	} else {
		roots = []string{
			"/usr/lib/jvm",
			"/Library/Java/JavaVirtualMachines",
		}
	}
	for _, root := range roots {
		entries, err := os.ReadDir(root)
		if err != nil {
			continue
		}
		for _, e := range entries {
			if e.IsDir() {
				add(filepath.Join(root, e.Name()))
			}
		}
	}
	return found
}
