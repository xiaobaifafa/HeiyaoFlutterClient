package config

import (
	"encoding/json"
	"os"
	"path/filepath"
)

const (
	DefaultPanelURL  = "https://lxiaohei.org/gateway/x7k9"
	DefaultSocksPort = 10808
	DefaultHTTPPort  = 10809
)

type Settings struct {
	PanelURL        string `json:"panel_url"`
	Email           string `json:"email"`
	AuthData        string `json:"auth_data"`
	SelectedGroupID string `json:"selected_group_id"`
	SocksPort       int    `json:"socks_port"`
	HTTPPort        int    `json:"http_port"`
	CorePath        string `json:"core_path"`
	AutoSysProxy    bool   `json:"auto_sys_proxy"`
}

func DefaultSettings() Settings {
	return Settings{
		PanelURL:     DefaultPanelURL,
		SocksPort:    DefaultSocksPort,
		HTTPPort:     DefaultHTTPPort,
		AutoSysProxy: true,
	}
}

func ConfigDir() (string, error) {
	base, err := os.UserConfigDir()
	if err != nil {
		base = "."
	}
	dir := filepath.Join(base, "HeiyaoNetwork")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	return dir, nil
}

func Load() Settings {
	def := DefaultSettings()
	dir, err := ConfigDir()
	if err != nil {
		return def
	}
	path := filepath.Join(dir, "settings.json")
	raw, err := os.ReadFile(path)
	if err != nil {
		return def
	}
	var s Settings
	if err := json.Unmarshal(raw, &s); err != nil {
		return def
	}
	if s.PanelURL == "" {
		s.PanelURL = DefaultPanelURL
	}
	if s.SocksPort < 1024 || s.SocksPort > 65535 {
		s.SocksPort = DefaultSocksPort
	}
	if s.HTTPPort < 1024 || s.HTTPPort > 65535 {
		s.HTTPPort = DefaultHTTPPort
	}
	return s
}

func Save(s Settings) error {
	dir, err := ConfigDir()
	if err != nil {
		return err
	}
	raw, err := json.MarshalIndent(s, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(filepath.Join(dir, "settings.json"), raw, 0o600)
}
