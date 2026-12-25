package core

import (
	"bufio"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"sync"
	"time"
)

const maxLogLines = 300

type Runner struct {
	mu       sync.Mutex
	workDir  string
	cmd      *exec.Cmd
	stopping bool
	logs     []string
	onLog    func(line string)
	onExit   func(err error)
}

func NewRunner(workDir string, onLog func(string), onExit func(error)) *Runner {
	return &Runner{
		workDir: workDir,
		logs:    make([]string, 0, maxLogLines),
		onLog:   onLog,
		onExit:  onExit,
	}
}

func (r *Runner) Start(exePath string, xrayConfigJSON []byte) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	r.stopLocked()

	if _, err := os.Stat(exePath); err != nil {
		return fmt.Errorf("未找到内核文件 %s（请将 xray-new.exe 放入程序同级 core 目录或在设置中指定路径）", exePath)
	}
	if err := os.MkdirAll(r.workDir, 0o755); err != nil {
		return err
	}

	cfgPath := filepath.Join(r.workDir, "split-client.runtime.json")
	if err := os.WriteFile(cfgPath, xrayConfigJSON, 0o600); err != nil {
		return fmt.Errorf("写入运行配置失败：%w", err)
	}

	cmd := exec.Command(exePath, "run", "-c", cfgPath)
	cmd.Dir = filepath.Dir(exePath)
	hideWindow(cmd)

	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return err
	}
	stderr, err := cmd.StderrPipe()
	if err != nil {
		return err
	}

	r.stopping = false
	if err := cmd.Start(); err != nil {
		return fmt.Errorf("启动内核进程失败：%w", err)
	}
	r.cmd = cmd
	r.appendLogLocked(fmt.Sprintf("[client] 已启动内核 PID=%d (%s)", cmd.Process.Pid, filepath.Base(exePath)))

	go r.streamPipe(stdout)
	go r.streamPipe(stderr)

	go func(c *exec.Cmd) {
		waitErr := c.Wait()
		r.mu.Lock()
		wasStopping := r.stopping
		if r.cmd == c {
			r.cmd = nil
		}
		if !wasStopping {
			r.appendLogLocked(fmt.Sprintf("[client] 内核意外退出: %v", waitErr))
		}
		r.mu.Unlock()

		if !wasStopping && r.onExit != nil {
			r.onExit(waitErr)
		}
	}(cmd)

	return nil
}

func (r *Runner) Stop() {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.stopLocked()
}

func (r *Runner) stopLocked() {
	if r.cmd != nil && r.cmd.Process != nil {
		r.stopping = true
		_ = r.cmd.Process.Kill()
		r.cmd = nil
		r.appendLogLocked("[client] 已停止内核进程")
	}
}

func (r *Runner) Running() bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.cmd != nil && r.cmd.Process != nil
}

func (r *Runner) Logs() []string {
	r.mu.Lock()
	defer r.mu.Unlock()
	out := make([]string, len(r.logs))
	copy(out, r.logs)
	return out
}

func (r *Runner) ClearLogs() {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.logs = r.logs[:0]
}

func (r *Runner) AppendClientLog(msg string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.appendLogLocked("[client] " + msg)
}

func (r *Runner) appendLogLocked(line string) {
	stamped := fmt.Sprintf("%s %s", time.Now().Format("15:04:05"), line)
	if len(r.logs) >= maxLogLines {
		r.logs = r.logs[1:]
	}
	r.logs = append(r.logs, stamped)
	if r.onLog != nil {
		go r.onLog(stamped)
	}
}

func (r *Runner) streamPipe(rc io.ReadCloser) {
	scanner := bufio.NewScanner(rc)
	buf := make([]byte, 0, 64*1024)
	scanner.Buffer(buf, 512*1024)
	for scanner.Scan() {
		line := scanner.Text()
		r.mu.Lock()
		r.appendLogLocked(line)
		r.mu.Unlock()
	}
}
