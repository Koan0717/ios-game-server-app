package api

import (
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
)

// HostSystemInfo describes hardware capacity, network endpoints, and detected Java runtimes on this host.
type HostSystemInfo struct {
	OS            string   `json:"os"`
	Arch          string   `json:"arch"`
	Hostname      string   `json:"hostname"`
	Port          string   `json:"port"`
	LanIPs        []string `json:"lanIps"`
	TailscaleIP   string   `json:"tailscaleIp"`
	CPUCores      int      `json:"cpuCores"`
	TotalMemoryMb int64    `json:"totalMemoryMb"`
	FreeMemoryMb  int64    `json:"freeMemoryMb"`
	DetectedJavas []string `json:"detectedJavas"`
	RuntimeMode   string   `json:"runtimeMode"`
}

// classifyHostIPv4 categorizes an IPv4 address as "tailscale" (100.64.0.0/10),
// "lan" (RFC 1918 private ranges), or "" otherwise.
func classifyHostIPv4(ip net.IP) string {
	v4 := ip.To4()
	if v4 == nil || v4.IsLoopback() {
		return ""
	}
	if v4[0] == 100 && v4[1] >= 64 && v4[1] <= 127 {
		return "tailscale"
	}
	if v4[0] == 10 ||
		(v4[0] == 172 && v4[1] >= 16 && v4[1] <= 31) ||
		(v4[0] == 192 && v4[1] == 168) {
		return "lan"
	}
	return ""
}

func collectHostAddresses() (lanIPs []string, tailscaleIP string) {
	lanIPs = []string{}
	ifaces, err := net.Interfaces()
	if err != nil {
		return lanIPs, ""
	}
	seen := make(map[string]struct{})
	for _, iface := range ifaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, addr := range addrs {
			var ip net.IP
			switch v := addr.(type) {
			case *net.IPNet:
				ip = v.IP
			case *net.IPAddr:
				ip = v.IP
			}
			if ip == nil {
				continue
			}
			kind := classifyHostIPv4(ip)
			if kind == "" {
				continue
			}
			s := ip.To4().String()
			if kind == "tailscale" && tailscaleIP == "" {
				tailscaleIP = s
			} else if kind == "lan" {
				if _, ok := seen[s]; !ok {
					seen[s] = struct{}{}
					lanIPs = append(lanIPs, s)
				}
			}
		}
	}
	return lanIPs, tailscaleIP
}

func collectHostSystemInfo(runtimeMode, port string) HostSystemInfo {
	totalMb, freeMb := readHostMemoryMb()
	hostname, _ := os.Hostname()
	lanIPs, tailscaleIP := collectHostAddresses()
	return HostSystemInfo{
		OS:            runtime.GOOS,
		Arch:          runtime.GOARCH,
		Hostname:      hostname,
		Port:          port,
		LanIPs:        lanIPs,
		TailscaleIP:   tailscaleIP,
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
