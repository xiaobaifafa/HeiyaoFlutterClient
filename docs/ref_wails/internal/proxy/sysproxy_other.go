//go:build !windows

package proxy

type Backup struct {
	HasBackup bool
}

func EnableSystemProxy(server string) (Backup, error) {
	return Backup{HasBackup: false}, nil
}

func RestoreSystemProxy(b Backup) error {
	return nil
}

// GetSystemProxyURL 非 Windows 平台默认返回空字符串
func GetSystemProxyURL() string {
	return ""
}
