package api

import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"strings"
	"time"

	"heiyao-split-client/internal/proxy"
)

const clientUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) HeiyaoNetwork/1.0.4"

type Client struct {
	BaseURL         string
	directTransport *http.Transport
	HTTPClient      *http.Client
}

type LoginResponse struct {
	Status  string `json:"status"`
	Message string `json:"message"`
	Data    struct {
		Token    string `json:"token"`
		AuthData string `json:"auth_data"`
		IsAdmin  bool   `json:"is_admin"`
	} `json:"data"`
}

type UserSummary struct {
	UUID           string `json:"uuid"`
	Email          string `json:"email"`
	GroupID        int    `json:"group_id"`
	PlanID         int    `json:"plan_id"`
	Upload         int64  `json:"u"`
	Download       int64  `json:"d"`
	TransferEnable int64  `json:"transfer_enable"`
	ExpiredAt      *int64 `json:"expired_at"`
}

type PeerRealityConfig struct {
	ServerNames []string `json:"server_names"`
	PublicKey   string   `json:"public_key"`
	ShortIDs    []string `json:"short_ids"`
	Fingerprint string   `json:"fingerprint"`
	SpiderX     string   `json:"spider_x,omitempty"`
}

type PeerTLSConfig struct {
	ServerName    string   `json:"server_name"`
	Fingerprint   string   `json:"fingerprint"`
	Insecure      bool     `json:"insecure"`
	AllowInsecure bool     `json:"allow_insecure"`
	ALPN          []string `json:"alpn,omitempty"`
}

type PeerConfig struct {
	PeerID        int                `json:"peer_id"`
	NodeID        int                `json:"node_id"`
	Name          string             `json:"name"`
	Host          string             `json:"host"`
	Port          int                `json:"port"`
	ServerPort    int                `json:"server_port"`
	Addr          string             `json:"addr"`
	Security      string             `json:"security"`
	SecurityMode  string             `json:"security_mode"`
	SNI           string             `json:"sni"`
	Fingerprint   string             `json:"fingerprint"`
	PaddingScheme string             `json:"padding_scheme,omitempty"`
	Reality       *PeerRealityConfig `json:"reality,omitempty"`
	TLS           *PeerTLSConfig     `json:"tls,omitempty"`
}

type SplitGroup struct {
	ID             string         `json:"id"`
	DBID           int            `json:"db_id"`
	NodeID         int            `json:"node_id"`
	Sort           int            `json:"sort"`
	Name           string         `json:"name"`
	Rate           float64        `json:"rate"`
	TrafficLimitGB float64        `json:"traffic_limit_gb"`
	Tags           []string       `json:"tags"`
	RoleMode       string         `json:"role_mode"`
	UDPSticky      bool           `json:"udp_sticky"`
	PolicyPreset   string         `json:"policy_preset"`
	Rotation       map[string]any `json:"rotation"`
	KeepalivePad   map[string]any `json:"keepalive_pad"`
	PaddingScheme  string         `json:"padding_scheme"`
	Peers          []PeerConfig   `json:"peers"`
}

type GroupsPayload struct {
	PluginVersion string       `json:"plugin_version"`
	UserUUID      string       `json:"user_uuid"`
	User          UserSummary  `json:"user"`
	Groups        []SplitGroup `json:"groups"`
}

// ResolveAPIBase 规范化 API 根路径，兼容混淆前缀（如 /gateway/x7k9）、子路径反代（如 /app）与直连后端域名
func ResolveAPIBase(raw string) string {
	trimmed := strings.TrimRight(strings.TrimSpace(raw), "/")
	if trimmed == "" {
		return ""
	}
	u, err := url.Parse(trimmed)
	if err != nil {
		if strings.Contains(trimmed, "/gateway/") && strings.HasSuffix(trimmed, "/api/v1") {
			return strings.TrimSuffix(trimmed, "/api/v1")
		}
		if strings.Contains(trimmed, "/gateway/") || strings.HasSuffix(trimmed, "/api/v1") {
			return trimmed
		}
		return trimmed + "/api/v1"
	}
	p := strings.TrimRight(u.Path, "/")
	if strings.Contains(p, "/gateway/") && strings.HasSuffix(p, "/api/v1") {
		p = strings.TrimRight(strings.TrimSuffix(p, "/api/v1"), "/")
		u.Path = p
		return strings.TrimRight(u.String(), "/")
	}
	if strings.Contains(p, "/gateway/") || strings.HasSuffix(p, "/api/v1") {
		u.Path = p
		return strings.TrimRight(u.String(), "/")
	}
	u.Path = p + "/api/v1"
	return strings.TrimRight(u.String(), "/")
}

func makeIPv4Dialer(dialTimeout time.Duration, ipOffset int) func(ctx context.Context, network, addr string) (net.Conn, error) {
	dialer := &net.Dialer{
		Timeout:   dialTimeout,
		KeepAlive: 30 * time.Second,
	}
	return func(ctx context.Context, network, addr string) (net.Conn, error) {
		host, port, err := net.SplitHostPort(addr)
		if err != nil {
			return dialer.DialContext(ctx, network, addr)
		}
		if ip := net.ParseIP(host); ip != nil {
			if ip.To4() != nil {
				return dialer.DialContext(ctx, "tcp4", addr)
			}
			return dialer.DialContext(ctx, network, addr)
		}

		resolveCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
		ipAddrs, err := net.DefaultResolver.LookupIPAddr(resolveCtx, host)
		cancel()

		if err == nil {
			var v4 []string
			for _, entry := range ipAddrs {
				if entry.IP.To4() != nil {
					v4 = append(v4, entry.IP.String())
				}
			}
			if len(v4) > 0 {
				var lastErr error
				start := ipOffset % len(v4)
				for i := 0; i < len(v4); i++ {
					target := net.JoinHostPort(v4[(start+i)%len(v4)], port)
					conn, dialErr := dialer.DialContext(ctx, "tcp4", target)
					if dialErr == nil {
						return conn, nil
					}
					lastErr = dialErr
				}
				return nil, lastErr
			}
		}

		return dialer.DialContext(ctx, "tcp", addr)
	}
}

func newTransport(ipOffset int, forceTLS12 bool, proxyURL *url.URL, disableKeepAlive bool) *http.Transport {
	tlsCfg := &tls.Config{
		MinVersion: tls.VersionTLS12,
	}
	if forceTLS12 {
		tlsCfg.MaxVersion = tls.VersionTLS12
	}
	dialFn := makeIPv4Dialer(8*time.Second, ipOffset)
	var proxyFn func(*http.Request) (*url.URL, error)
	if proxyURL != nil {
		proxyFn = http.ProxyURL(proxyURL)
		dialer := &net.Dialer{
			Timeout:   8 * time.Second,
			KeepAlive: 30 * time.Second,
		}
		dialFn = dialer.DialContext
	}

	return &http.Transport{
		Proxy:                 proxyFn,
		DialContext:           dialFn,
		ForceAttemptHTTP2:     false,
		TLSNextProto:          make(map[string]func(authority string, c *tls.Conn) http.RoundTripper),
		TLSClientConfig:       tlsCfg,
		DisableKeepAlives:     disableKeepAlive,
		MaxIdleConns:          8,
		MaxIdleConnsPerHost:   4,
		IdleConnTimeout:       60 * time.Second,
		TLSHandshakeTimeout:   15 * time.Second,
		ResponseHeaderTimeout: 18 * time.Second,
		ExpectContinueTimeout: 2 * time.Second,
	}
}

func detectReachableProxyURL() *url.URL {
	candidates := []string{
		proxy.GetSystemProxyURL(),
		os.Getenv("HTTPS_PROXY"),
		os.Getenv("https_proxy"),
		os.Getenv("HTTP_PROXY"),
		os.Getenv("http_proxy"),
	}
	seen := map[string]bool{}
	for _, raw := range candidates {
		raw = strings.TrimSpace(raw)
		if raw == "" {
			continue
		}
		if !strings.Contains(raw, "://") {
			raw = "http://" + raw
		}
		if seen[raw] {
			continue
		}
		seen[raw] = true
		u, err := url.Parse(raw)
		if err != nil || u.Host == "" {
			continue
		}
		conn, err := net.DialTimeout("tcp", u.Host, 600*time.Millisecond)
		if err == nil {
			_ = conn.Close()
			return u
		}
	}
	return nil
}

func NewClient(baseURL string) *Client {
	directTr := newTransport(0, false, nil, false)
	return &Client{
		BaseURL:         ResolveAPIBase(baseURL),
		directTransport: directTr,
		HTTPClient: &http.Client{
			Transport: directTr,
			Timeout:   30 * time.Second,
		},
	}
}

func (c *Client) doWithFallback(method, fullURL string, body []byte, headers map[string]string) (*http.Response, []byte, error) {
	runOnce := func(httpClient *http.Client) (*http.Response, []byte, error) {
		var reader io.Reader
		if len(body) > 0 {
			reader = bytes.NewReader(body)
		}
		req, err := http.NewRequest(method, fullURL, reader)
		if err != nil {
			return nil, nil, err
		}
		req.Header.Set("Accept", "application/json")
		req.Header.Set("User-Agent", clientUserAgent)
		for k, v := range headers {
			req.Header.Set(k, v)
		}
		resp, err := httpClient.Do(req)
		if err != nil {
			return nil, nil, err
		}
		raw, readErr := io.ReadAll(resp.Body)
		_ = resp.Body.Close()
		if readErr != nil {
			return nil, nil, readErr
		}
		return resp, raw, nil
	}

	// 第 1 次：直连 IPv4 + HTTP/1.1 Keep-Alive（Login 与 FetchGroups 复用同一条 TLS 连接）
	resp, raw, err := runOnce(c.HTTPClient)
	if err == nil {
		return resp, raw, nil
	}
	c.directTransport.CloseIdleConnections()
	lastErr := err

	// 第 2 次：直连 IPv4 新建连接，轮换下一个 A 记录 IP 并限制 TLS 1.2 兜底
	retryTr := newTransport(1, true, nil, true)
	retryClient := &http.Client{Transport: retryTr, Timeout: 28 * time.Second}
	resp, raw, err = runOnce(retryClient)
	retryTr.CloseIdleConnections()
	if err == nil {
		return resp, raw, nil
	}
	lastErr = err

	// 第 3 次：若本机系统代理/环境变量代理端口可达，自动借道系统代理完成 API 请求
	if proxyURL := detectReachableProxyURL(); proxyURL != nil {
		proxyTr := newTransport(0, false, proxyURL, true)
		proxyClient := &http.Client{Transport: proxyTr, Timeout: 25 * time.Second}
		resp, raw, err = runOnce(proxyClient)
		proxyTr.CloseIdleConnections()
		if err == nil {
			return resp, raw, nil
		}
		lastErr = fmt.Errorf("%w (系统代理 %s 回退亦失败: %v)", lastErr, proxyURL.Host, err)
	}

	return nil, nil, lastErr
}

func extractErrorMessage(raw []byte, statusCode int) string {
	var errObj struct {
		Message string `json:"message"`
		Error   string `json:"error"`
	}
	if err := json.Unmarshal(raw, &errObj); err == nil {
		if strings.TrimSpace(errObj.Message) != "" {
			return errObj.Message
		}
		if strings.TrimSpace(errObj.Error) != "" {
			return errObj.Error
		}
	}
	text := strings.TrimSpace(string(raw))
	if len(text) > 180 {
		text = text[:180] + "..."
	}
	if text == "" {
		return fmt.Sprintf("HTTP %d", statusCode)
	}
	return fmt.Sprintf("HTTP %d: %s", statusCode, text)
}

func (c *Client) Login(email, password string) (string, error) {
	body, _ := json.Marshal(map[string]string{
		"email":    strings.TrimSpace(email),
		"password": password,
	})
	resp, raw, err := c.doWithFallback(
		http.MethodPost,
		c.BaseURL+"/passport/auth/login",
		body,
		map[string]string{"Content-Type": "application/json"},
	)
	if err != nil {
		return "", fmt.Errorf("无法连接面板 %s: %w", c.BaseURL, err)
	}
	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("登录失败：%s", extractErrorMessage(raw, resp.StatusCode))
	}

	var parsed LoginResponse
	if err := json.Unmarshal(raw, &parsed); err != nil {
		return "", fmt.Errorf("解析登录响应失败：%w", err)
	}
	if strings.TrimSpace(parsed.Data.AuthData) == "" {
		return "", fmt.Errorf("登录响应缺少 auth_data，请检查账号密码")
	}
	return parsed.Data.AuthData, nil
}

func (c *Client) FetchGroups(authData string) (*GroupsPayload, error) {
	resp, raw, err := c.doWithFallback(
		http.MethodGet,
		c.BaseURL+"/user/split-anytls/groups",
		nil,
		map[string]string{"Authorization": authData},
	)
	if err != nil {
		return nil, fmt.Errorf("拉取线路失败：%w", err)
	}
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("拉取线路失败：%s", extractErrorMessage(raw, resp.StatusCode))
	}

	var wrap struct {
		Data GroupsPayload `json:"data"`
	}
	if err := json.Unmarshal(raw, &wrap); err != nil {
		return nil, fmt.Errorf("解析线路数据失败：%w", err)
	}
	return &wrap.Data, nil
}

func (c *Client) FetchXrayConfig(authData, groupID string, socksPort, httpPort int) ([]byte, error) {
	endpoint := fmt.Sprintf(
		"%s/user/split-anytls/groups/%s/xray-config?socks_port=%d&http_port=%d&loglevel=warning",
		c.BaseURL,
		url.PathEscape(groupID),
		socksPort,
		httpPort,
	)
	resp, raw, err := c.doWithFallback(
		http.MethodGet,
		endpoint,
		nil,
		map[string]string{"Authorization": authData},
	)
	if err != nil {
		return nil, fmt.Errorf("拉取内核配置失败：%w", err)
	}
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("拉取内核配置失败：%s", extractErrorMessage(raw, resp.StatusCode))
	}

	var wrap struct {
		Data struct {
			GroupID    string          `json:"group_id"`
			GroupName  string          `json:"group_name"`
			XrayConfig json.RawMessage `json:"xray_config"`
		} `json:"data"`
	}
	if err := json.Unmarshal(raw, &wrap); err != nil {
		return nil, fmt.Errorf("解析内核配置失败：%w", err)
	}
	cfg := bytes.TrimSpace(wrap.Data.XrayConfig)
	if len(cfg) == 0 {
		return nil, fmt.Errorf("服务端返回的 xray_config 为空")
	}
	return cfg, nil
}

func formatHostPort(host string, port int) string {
	host = strings.TrimSpace(host)
	if strings.Contains(host, ":") && !strings.HasPrefix(host, "[") {
		return fmt.Sprintf("[%s]:%d", host, port)
	}
	return fmt.Sprintf("%s:%d", host, port)
}

func buildPolicyPeer(peer PeerConfig, id int, addr string) map[string]any {
	sec := strings.ToLower(strings.TrimSpace(peer.Security))
	if sec == "" {
		sec = strings.ToLower(strings.TrimSpace(peer.SecurityMode))
	}
	if sec != "reality" {
		sec = "tls"
	}

	entry := map[string]any{
		"id":            id,
		"addr":          addr,
		"security_mode": sec,
	}

	if sec == "reality" {
		fp := strings.TrimSpace(peer.Fingerprint)
		if fp == "" {
			fp = "chrome"
		}
		var serverNames []string
		var shortIDs []string
		var pubKey, spiderX string
		if peer.Reality != nil {
			serverNames = peer.Reality.ServerNames
			shortIDs = peer.Reality.ShortIDs
			pubKey = peer.Reality.PublicKey
			spiderX = peer.Reality.SpiderX
			if strings.TrimSpace(peer.Reality.Fingerprint) != "" {
				fp = peer.Reality.Fingerprint
			}
		}
		if len(serverNames) == 0 && strings.TrimSpace(peer.SNI) != "" {
			serverNames = []string{strings.TrimSpace(peer.SNI)}
		}
		if serverNames == nil {
			serverNames = []string{}
		}
		if shortIDs == nil {
			shortIDs = []string{}
		}
		rBlock := map[string]any{
			"server_names": serverNames,
			"public_key":   pubKey,
			"short_ids":    shortIDs,
			"fingerprint":  fp,
		}
		if strings.TrimSpace(spiderX) != "" {
			rBlock["spider_x"] = spiderX
		}
		entry["reality"] = rBlock
	} else {
		fp := strings.TrimSpace(peer.Fingerprint)
		if fp == "" {
			fp = "chrome"
		}
		serverName := strings.TrimSpace(peer.SNI)
		insecure := false
		var alpn []string
		if peer.TLS != nil {
			if strings.TrimSpace(peer.TLS.ServerName) != "" {
				serverName = peer.TLS.ServerName
			}
			if strings.TrimSpace(peer.TLS.Fingerprint) != "" {
				fp = peer.TLS.Fingerprint
			}
			insecure = peer.TLS.Insecure || peer.TLS.AllowInsecure
			alpn = peer.TLS.ALPN
		}
		tBlock := map[string]any{
			"server_name": serverName,
			"fingerprint": fp,
			"insecure":    insecure,
		}
		if len(alpn) > 0 {
			tBlock["alpn"] = alpn
		}
		entry["tls"] = tBlock
	}

	return entry
}

// RenderLocalXrayConfig 直接根据已拉取的线路组数据在本地生成与服务端完全一致的 Xray 配置，免二次网络请求
func RenderLocalXrayConfig(userUUID string, g SplitGroup, socksPort, httpPort int, logLevel string) ([]byte, error) {
	if strings.TrimSpace(userUUID) == "" {
		return nil, fmt.Errorf("缺少用户 UUID")
	}
	if len(g.Peers) < 2 {
		return nil, fmt.Errorf("线路组 %s 缺少双通道 Peer 配置", g.Name)
	}
	if logLevel == "" {
		logLevel = "warning"
	}

	peerA := g.Peers[0]
	peerB := g.Peers[1]
	addrA := strings.TrimSpace(peerA.Addr)
	if addrA == "" {
		addrA = formatHostPort(peerA.Host, peerA.Port)
	}
	addrB := strings.TrimSpace(peerB.Addr)
	if addrB == "" {
		addrB = formatHostPort(peerB.Host, peerB.Port)
	}

	topFP := strings.TrimSpace(peerA.Fingerprint)
	if topFP == "" {
		topFP = "chrome"
	}
	topInsecure := (peerA.Security == "tls" && peerA.TLS != nil && (peerA.TLS.Insecure || peerA.TLS.AllowInsecure)) ||
		(peerB.Security == "tls" && peerB.TLS != nil && (peerB.TLS.Insecure || peerB.TLS.AllowInsecure))

	roleMode := strings.TrimSpace(g.RoleMode)
	if roleMode == "" {
		roleMode = "random_alternate"
	}

	cfg := map[string]any{
		"log": map[string]any{
			"loglevel": logLevel,
		},
		"inbounds": []any{
			map[string]any{
				"tag":      "socks-in",
				"listen":   "127.0.0.1",
				"port":     socksPort,
				"protocol": "socks",
				"settings": map[string]any{
					"auth": "noauth",
					"udp":  true,
				},
				"sniffing": map[string]any{
					"enabled":      true,
					"destOverride": []string{"http", "tls"},
				},
			},
			map[string]any{
				"tag":      "http-in",
				"listen":   "127.0.0.1",
				"port":     httpPort,
				"protocol": "http",
				"sniffing": map[string]any{
					"enabled":      true,
					"destOverride": []string{"http", "tls"},
				},
			},
		},
		"outbounds": []any{
			map[string]any{
				"tag":      "split-proxy",
				"protocol": "split-anytls",
				"settings": map[string]any{
					"psk":         userUUID,
					"peer_a":      addrA,
					"peer_b":      addrB,
					"fingerprint": topFP,
					"insecure":    topInsecure,
					"policy": map[string]any{
						"rotation":      g.Rotation,
						"keepalive_pad": g.KeepalivePad,
						"scheduler": map[string]any{
							"role_mode":  roleMode,
							"udp_sticky": g.UDPSticky,
						},
						"peers": map[string]any{
							"peer_a": buildPolicyPeer(peerA, 1, addrA),
							"peer_b": buildPolicyPeer(peerB, 2, addrB),
						},
					},
				},
			},
			map[string]any{
				"tag":      "direct",
				"protocol": "freedom",
			},
		},
		"routing": map[string]any{
			"domainStrategy": "AsIs",
			"rules": []any{
				map[string]any{
					"type": "field",
					"ip": []string{
						"127.0.0.0/8",
						"10.0.0.0/8",
						"172.16.0.0/12",
						"192.168.0.0/16",
						"::1/128",
						"fc00::/7",
						"fe80::/10",
					},
					"outboundTag": "direct",
				},
				map[string]any{
					"type":        "field",
					"network":     "tcp,udp",
					"outboundTag": "split-proxy",
				},
			},
		},
	}

	return json.MarshalIndent(cfg, "", "  ")
}
