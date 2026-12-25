package proxy

import (
	"net/url"
	"strings"
)

// ParseWindowsProxyServer 解析 Windows 注册表 ProxyServer 字段，支持 "host:port"、"http://host:port" 和 "http=...;https=...;socks=..." 格式
func ParseWindowsProxyServer(raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return ""
	}
	if !strings.Contains(raw, "=") {
		if strings.Contains(raw, "://") {
			if u, err := url.Parse(raw); err == nil && u.Host != "" {
				return u.String()
			}
			return ""
		}
		return "http://" + raw
	}

	candidates := map[string]string{}
	for _, part := range strings.Split(raw, ";") {
		part = strings.TrimSpace(part)
		if part == "" {
			continue
		}
		kv := strings.SplitN(part, "=", 2)
		if len(kv) != 2 {
			continue
		}
		k := strings.ToLower(strings.TrimSpace(kv[0]))
		v := strings.TrimSpace(kv[1])
		if v != "" {
			candidates[k] = v
		}
	}

	for _, key := range []string{"https", "http"} {
		if v, ok := candidates[key]; ok {
			if strings.Contains(v, "://") {
				return v
			}
			return "http://" + v
		}
	}
	for _, key := range []string{"socks5", "socks"} {
		if v, ok := candidates[key]; ok {
			if strings.Contains(v, "://") {
				return v
			}
			return "socks5://" + v
		}
	}
	return ""
}
