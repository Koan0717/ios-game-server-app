package api

import (
	"fmt"
	"strconv"
	"strings"
)

// numericProperties lists server.properties keys that must hold a plain ASCII
// integer, with the minimum accepted value.
var numericProperties = map[string]int{
	"max-players":         1,
	"view-distance":       0,
	"simulation-distance": 0,
	"server-port":         1,
	"spawn-protection":    0,
}

// validateNumericProperties rejects non-numeric values and non-ASCII digits
// (e.g. full-width "２０" typed with a Japanese IME) for numeric properties.
func validateNumericProperties(props map[string]string) error {
	for key, min := range numericProperties {
		raw, ok := props[key]
		if !ok {
			continue
		}
		v := strings.TrimSpace(raw)
		if v == "" || !isASCIIDigits(v) {
			return fmt.Errorf("%s must be a number using half-width digits (0-9), got %q", key, raw)
		}
		n, err := strconv.Atoi(v)
		if err != nil || n < min {
			return fmt.Errorf("%s must be an integer >= %d, got %q", key, min, raw)
		}
	}
	return nil
}

func isASCIIDigits(s string) bool {
	for i := 0; i < len(s); i++ {
		if s[i] < '0' || s[i] > '9' {
			return false
		}
	}
	return true
}
