//go:build windows

package proxy

import (
	"fmt"
	"syscall"

	"golang.org/x/sys/windows/registry"
)

const (
	internetSettingsKey      = `Software\Microsoft\Windows\CurrentVersion\Internet Settings`
	defaultProxyOverride     = `localhost;127.*;10.*;172.16.*;172.17.*;172.18.*;172.19.*;172.20.*;172.21.*;172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;172.27.*;172.28.*;172.29.*;172.30.*;172.31.*;192.168.*;<local>`
	internetOptionSettingsCh = 39
	internetOptionRefresh    = 37
)

var (
	wininetDLL         = syscall.NewLazyDLL("wininet.dll")
	procInternetSetOpt = wininetDLL.NewProc("InternetSetOptionW")
)

type Backup struct {
	Enable        uint32
	ProxyServer   string
	ProxyOverride string
	HasBackup     bool
}

func notifyWinInet() {
	_, _, _ = procInternetSetOpt.Call(0, internetOptionSettingsCh, 0, 0)
	_, _, _ = procInternetSetOpt.Call(0, internetOptionRefresh, 0, 0)
}

func EnableSystemProxy(server string) (Backup, error) {
	k, err := registry.OpenKey(registry.CURRENT_USER, internetSettingsKey, registry.QUERY_VALUE|registry.SET_VALUE)
	if err != nil {
		return Backup{}, fmt.Errorf("打开系统代理注册表失败：%w", err)
	}
	defer k.Close()

	prevEnable, _, _ := k.GetIntegerValue("ProxyEnable")
	prevServer, _, _ := k.GetStringValue("ProxyServer")
	prevOverride, _, _ := k.GetStringValue("ProxyOverride")

	if err := k.SetDWordValue("ProxyEnable", 1); err != nil {
		return Backup{}, err
	}
	if err := k.SetStringValue("ProxyServer", server); err != nil {
		return Backup{}, fmt.Errorf("写入 ProxyServer 失败：%w", err)
	}
	_ = k.SetStringValue("ProxyOverride", defaultProxyOverride)

	notifyWinInet()

	return Backup{
		Enable:        uint32(prevEnable),
		ProxyServer:   prevServer,
		ProxyOverride: prevOverride,
		HasBackup:     true,
	}, nil
}

func RestoreSystemProxy(b Backup) error {
	k, err := registry.OpenKey(registry.CURRENT_USER, internetSettingsKey, registry.SET_VALUE)
	if err != nil {
		return err
	}
	defer k.Close()

	if !b.HasBackup {
		_ = k.SetDWordValue("ProxyEnable", 0)
		notifyWinInet()
		return nil
	}
	if b.ProxyServer != "" {
		_ = k.SetStringValue("ProxyServer", b.ProxyServer)
	}
	if b.ProxyOverride != "" {
		_ = k.SetStringValue("ProxyOverride", b.ProxyOverride)
	}
	err = k.SetDWordValue("ProxyEnable", b.Enable)
	notifyWinInet()
	return err
}

// GetSystemProxyURL 读取当前 Windows 系统代理地址，未启用时返回空字符串
func GetSystemProxyURL() string {
	k, err := registry.OpenKey(registry.CURRENT_USER, internetSettingsKey, registry.QUERY_VALUE)
	if err != nil {
		return ""
	}
	defer k.Close()

	enable, _, err := k.GetIntegerValue("ProxyEnable")
	if err != nil || enable == 0 {
		return ""
	}
	server, _, err := k.GetStringValue("ProxyServer")
	if err != nil {
		return ""
	}
	return ParseWindowsProxyServer(server)
}
