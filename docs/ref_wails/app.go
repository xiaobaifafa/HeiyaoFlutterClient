package main

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"

	"heiyao-split-client/internal/api"
	"heiyao-split-client/internal/config"
	"heiyao-split-client/internal/core"
	"heiyao-split-client/internal/proxy"

	"github.com/wailsapp/wails/v2/pkg/runtime"
)

type BootstrapState struct {
	Settings    config.Settings  `json:"settings"`
	LoggedIn    bool             `json:"logged_in"`
	Payload     *api.GroupsPayload `json:"payload"`
	Status      ConnectionStatus `json:"status"`
	DetectedExe string           `json:"detected_exe"`
}

type ConnectionStatus struct {
	Connected       bool   `json:"connected"`
	ActiveGroupID   string `json:"active_group_id"`
	ActiveGroupName string `json:"active_group_name"`
	SysProxyEnabled bool   `json:"sys_proxy_enabled"`
	SocksPort       int    `json:"socks_port"`
	HTTPPort        int    `json:"http_port"`
}

type App struct {
	ctx             context.Context
	mu              sync.Mutex
	settings        config.Settings
	runner          *core.Runner
	proxyBackup     proxy.Backup
	sysProxyActive  bool
	activeGroupID   string
	activeGroupName string
	lastPayload     *api.GroupsPayload
}

func NewApp() *App {
	return &App{
		settings: config.Load(),
	}
}

func (a *App) startup(ctx context.Context) {
	a.ctx = ctx
	dir, err := config.ConfigDir()
	if err != nil {
		dir = "."
	}
	a.runner = core.NewRunner(
		dir,
		func(line string) {
			if a.ctx != nil {
				runtime.EventsEmit(a.ctx, "xray:log", line)
			}
		},
		func(exitErr error) {
			a.mu.Lock()
			if a.sysProxyActive {
				_ = proxy.RestoreSystemProxy(a.proxyBackup)
				a.sysProxyActive = false
			}
			a.activeGroupID = ""
			a.activeGroupName = ""
			st := a.statusLocked()
			a.mu.Unlock()
			if a.ctx != nil {
				runtime.EventsEmit(a.ctx, "xray:state", st)
			}
		},
	)
}

func (a *App) shutdown(ctx context.Context) {
	_ = a.Disconnect()
}

func (a *App) DetectCorePath() string {
	exe, _ := os.Executable()
	exeDir := filepath.Dir(exe)
	candidates := []string{
		filepath.Join(exeDir, "core", "xray-new.exe"),
		filepath.Join(exeDir, "xray-new.exe"),
		filepath.Join(".", "core", "xray-new.exe"),
		filepath.Join(".", "xray-new.exe"),
		`C:\Users\Administrator\Desktop\Xray-core\xray-new.exe`,
	}
	for _, c := range candidates {
		if info, err := os.Stat(c); err == nil && !info.IsDir() {
			abs, err := filepath.Abs(c)
			if err == nil {
				return abs
			}
			return c
		}
	}
	return filepath.Join(exeDir, "core", "xray-new.exe")
}

func (a *App) GetBootstrapState() BootstrapState {
	a.mu.Lock()
	s := a.settings
	detected := a.DetectCorePath()
	if strings.TrimSpace(s.CorePath) == "" {
		s.CorePath = detected
		a.settings.CorePath = detected
	}
	a.mu.Unlock()

	state := BootstrapState{
		Settings:    s,
		LoggedIn:    false,
		Status:      a.GetStatus(),
		DetectedExe: detected,
	}

	if strings.TrimSpace(s.AuthData) != "" {
		client := api.NewClient(s.PanelURL)
		if payload, err := client.FetchGroups(s.AuthData); err == nil {
			a.mu.Lock()
			a.lastPayload = payload
			a.mu.Unlock()
			state.LoggedIn = true
			state.Payload = payload
		}
	}
	return state
}

func (a *App) Login(panelURL, email, password string) (*api.GroupsPayload, error) {
	panelURL = strings.TrimRight(strings.TrimSpace(panelURL), "/")
	if panelURL == "" {
		panelURL = config.DefaultPanelURL
	}
	email = strings.TrimSpace(email)
	if email == "" || password == "" {
		return nil, fmt.Errorf("请输入邮箱和密码")
	}

	client := api.NewClient(panelURL)
	authData, err := client.Login(email, password)
	if err != nil {
		return nil, err
	}

	payload, err := client.FetchGroups(authData)
	if err != nil {
		return nil, err
	}

	a.mu.Lock()
	a.settings.PanelURL = panelURL
	a.settings.Email = email
	a.settings.AuthData = authData
	if len(payload.Groups) > 0 && a.settings.SelectedGroupID == "" {
		a.settings.SelectedGroupID = payload.Groups[0].ID
	}
	a.lastPayload = payload
	_ = config.Save(a.settings)
	a.mu.Unlock()

	if a.runner != nil {
		a.runner.AppendClientLog(fmt.Sprintf("账号 %s 登录成功，共拉取 %d 条双通道线路", email, len(payload.Groups)))
	}
	return payload, nil
}

func (a *App) RefreshGroups() (*api.GroupsPayload, error) {
	a.mu.Lock()
	s := a.settings
	a.mu.Unlock()

	if strings.TrimSpace(s.AuthData) == "" {
		return nil, fmt.Errorf("尚未登录")
	}

	client := api.NewClient(s.PanelURL)
	payload, err := client.FetchGroups(s.AuthData)
	if err != nil {
		return nil, err
	}

	a.mu.Lock()
	a.lastPayload = payload
	a.mu.Unlock()

	if a.runner != nil {
		a.runner.AppendClientLog(fmt.Sprintf("已刷新线路列表，共 %d 条双通道线路", len(payload.Groups)))
	}
	return payload, nil
}

func (a *App) Logout() error {
	_ = a.Disconnect()
	a.mu.Lock()
	a.settings.AuthData = ""
	a.lastPayload = nil
	_ = config.Save(a.settings)
	a.mu.Unlock()
	return nil
}

func (a *App) SaveSettings(socksPort, httpPort int, corePath string, autoSysProxy bool) error {
	if socksPort < 1024 || socksPort > 65535 || httpPort < 1024 || httpPort > 65535 {
		return fmt.Errorf("本地端口必须在 1024 ~ 65535 之间")
	}
	if socksPort == httpPort {
		return fmt.Errorf("SOCKS5 端口与 HTTP 端口不能相同")
	}
	a.mu.Lock()
	a.settings.SocksPort = socksPort
	a.settings.HTTPPort = httpPort
	a.settings.CorePath = strings.TrimSpace(corePath)
	a.settings.AutoSysProxy = autoSysProxy
	err := config.Save(a.settings)
	a.mu.Unlock()
	return err
}

func (a *App) Connect(groupID string, enableSysProxy bool) (ConnectionStatus, error) {
	a.mu.Lock()
	s := a.settings
	payload := a.lastPayload
	a.mu.Unlock()

	if strings.TrimSpace(s.AuthData) == "" {
		return a.GetStatus(), fmt.Errorf("请先登录账号")
	}
	groupID = strings.TrimSpace(groupID)
	if groupID == "" {
		return a.GetStatus(), fmt.Errorf("请先选择一条双通道线路")
	}

	corePath := strings.TrimSpace(s.CorePath)
	if corePath == "" {
		corePath = a.DetectCorePath()
	}

	var targetGroup *api.SplitGroup
	groupName := groupID
	if payload != nil {
		for i := range payload.Groups {
			if payload.Groups[i].ID == groupID {
				gCopy := payload.Groups[i]
				targetGroup = &gCopy
				groupName = gCopy.Name
				break
			}
		}
	}

	var xrayCfg []byte
	var err error
	if targetGroup != nil && payload != nil && strings.TrimSpace(payload.UserUUID) != "" && len(targetGroup.Peers) >= 2 {
		xrayCfg, err = api.RenderLocalXrayConfig(payload.UserUUID, *targetGroup, s.SocksPort, s.HTTPPort, "warning")
		if err == nil && a.runner != nil {
			a.runner.AppendClientLog(fmt.Sprintf("已本地生成双通道配置 [%s] (SOCKS:%d / HTTP:%d)", groupName, s.SocksPort, s.HTTPPort))
		}
	}
	if len(xrayCfg) == 0 {
		client := api.NewClient(s.PanelURL)
		xrayCfg, err = client.FetchXrayConfig(s.AuthData, groupID, s.SocksPort, s.HTTPPort)
		if err != nil {
			return a.GetStatus(), err
		}
	}

	if err := a.runner.Start(corePath, xrayCfg); err != nil {
		return a.GetStatus(), err
	}

	a.mu.Lock()
	a.settings.SelectedGroupID = groupID
	a.settings.AutoSysProxy = enableSysProxy
	_ = config.Save(a.settings)

	if a.sysProxyActive {
		_ = proxy.RestoreSystemProxy(a.proxyBackup)
		a.sysProxyActive = false
	}

	if enableSysProxy {
		proxyAddr := fmt.Sprintf("127.0.0.1:%d", s.HTTPPort)
		backup, err := proxy.EnableSystemProxy(proxyAddr)
		if err != nil {
			a.runner.AppendClientLog("设置系统代理失败: " + err.Error())
		} else {
			a.proxyBackup = backup
			a.sysProxyActive = true
			a.runner.AppendClientLog("已开启 Windows 系统代理 -> " + proxyAddr)
		}
	}

	a.activeGroupID = groupID
	a.activeGroupName = groupName
	st := a.statusLocked()
	a.mu.Unlock()

	if a.ctx != nil {
		runtime.EventsEmit(a.ctx, "xray:state", st)
	}
	return st, nil
}

func (a *App) Disconnect() error {
	if a.runner != nil {
		a.runner.Stop()
	}

	a.mu.Lock()
	if a.sysProxyActive {
		_ = proxy.RestoreSystemProxy(a.proxyBackup)
		a.sysProxyActive = false
		if a.runner != nil {
			a.runner.AppendClientLog("已还原 Windows 系统代理")
		}
	}
	a.activeGroupID = ""
	a.activeGroupName = ""
	st := a.statusLocked()
	a.mu.Unlock()

	if a.ctx != nil {
		runtime.EventsEmit(a.ctx, "xray:state", st)
	}
	return nil
}

func (a *App) GetStatus() ConnectionStatus {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.statusLocked()
}

func (a *App) statusLocked() ConnectionStatus {
	running := a.runner != nil && a.runner.Running()
	return ConnectionStatus{
		Connected:       running,
		ActiveGroupID:   a.activeGroupID,
		ActiveGroupName: a.activeGroupName,
		SysProxyEnabled: a.sysProxyActive,
		SocksPort:       a.settings.SocksPort,
		HTTPPort:        a.settings.HTTPPort,
	}
}

func (a *App) GetLogs() []string {
	if a.runner == nil {
		return []string{}
	}
	return a.runner.Logs()
}

func (a *App) ClearLogs() {
	if a.runner != nil {
		a.runner.ClearLogs()
	}
}
