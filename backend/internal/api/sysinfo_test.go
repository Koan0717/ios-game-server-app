package api

import (
	"net"
	"testing"
)

func TestClassifyHostIPv4(t *testing.T) {
	cases := []struct {
		ip   string
		want string
	}{
		{"100.84.19.72", "tailscale"},
		{"100.64.0.1", "tailscale"},
		{"100.127.255.254", "tailscale"},
		{"192.168.1.24", "lan"},
		{"10.0.0.5", "lan"},
		{"172.16.10.2", "lan"},
		{"127.0.0.1", ""},
		{"8.8.8.8", ""},
	}
	for _, tc := range cases {
		got := classifyHostIPv4(net.ParseIP(tc.ip))
		if got != tc.want {
			t.Errorf("classifyHostIPv4(%s) = %q, want %q", tc.ip, got, tc.want)
		}
	}
}

func TestCollectHostSystemInfoFields(t *testing.T) {
	info := collectHostSystemInfo("native", "8080")
	if info.RuntimeMode != "native" {
		t.Fatalf("RuntimeMode = %q, want native", info.RuntimeMode)
	}
	if info.Port != "8080" {
		t.Fatalf("Port = %q, want 8080", info.Port)
	}
	if info.LanIPs == nil {
		t.Fatal("LanIPs must be non-nil slice")
	}
	if info.CPUCores <= 0 {
		t.Fatalf("CPUCores = %d, want > 0", info.CPUCores)
	}
}
