package main

// #cgo linux LDFLAGS: -lace_napi.z
import "C"

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/metacubex/mihomo/component/process"
	"github.com/metacubex/mihomo/config"
	M "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/hub/executor"
	"github.com/metacubex/mihomo/listener"
	"github.com/metacubex/mihomo/listener/sing_tun"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

type request struct {
	Action  string
	Value   string
	Group   string
	Source  string
	Options updateOptions
}

var engine struct {
	sync.RWMutex
	server   net.Listener
	ctx      context.Context
	cancel   context.CancelFunc
	group    string
	device   *sing_tun.Listener
	prepared bool
}

type reply map[string]any

func main() {}

//export Dispatch
func Dispatch(directory, data *C.char, fd C.int) (result *C.char) {
	defer func() {
		if recover() != nil {
			result = C.CString(`{"error":"Core request failed"}`)
		}
	}()
	var req request
	err := json.Unmarshal([]byte(C.GoString(data)), &req)
	var r reply
	if err == nil {
		r, err = run(C.GoString(directory), req, int(fd))
	}
	if err != nil {
		r = reply{"error": err.Error()}
	}
	if r == nil {
		r = reply{}
	}
	bytes, _ := json.Marshal(r)
	return C.CString(string(bytes))
}

func profile(text string) (*config.RawConfig, error) {
	raw, err := config.UnmarshalRawConfig([]byte(text))
	if err != nil || len(raw.Proxy)+len(raw.ProxyProvider)+len(raw.Rule)+len(raw.ProxyGroup) == 0 {
		return nil, errors.New("Invalid Mihomo YAML")
	}
	// HarmonyOS owns routing. A profile cannot open additional desktop listeners.
	raw.Port, raw.SocksPort, raw.RedirPort, raw.TProxyPort, raw.MixedPort = 0, 0, 0, 0, 0
	raw.ShadowSocksConfig, raw.VmessConfig, raw.Interface = "", "", ""
	raw.Listeners, raw.Tunnels = nil, nil
	raw.ExternalController, raw.ExternalControllerTLS, raw.ExternalControllerUnix, raw.ExternalControllerPipe = "", "", "", ""
	raw.ExternalUI, raw.ExternalUIURL, raw.ExternalDohServer = "", "", ""
	raw.AllowLan, raw.IPTables.Enable, raw.TuicServer.Enable, raw.NTP.Enable, raw.GeoAutoUpdate = false, false, false, false, false
	raw.FindProcessMode = process.FindProcessOff
	raw.RoutingMark = 0
	raw.Profile.StoreSelected = true
	raw.IPv6, raw.DNS.IPv6 = false, false
	raw.DNS.Enable, raw.DNS.Listen, raw.DNS.FakeIPRange = true, "", "198.18.0.1/16"
	raw.Tun = config.RawTun{Stack: M.TunGvisor, Device: "vpn-tun", MTU: 1500, DNSHijack: []string{"any:53", "tcp://any:53"}, ProcessorsPerChannel: 1}
	return raw, nil
}

func run(dir string, req request, fd int) (reply, error) {
	socket := filepath.Join(dir, "control.sock")
	switch req.Action {
	case "redirect":
		return redirectTarget(req.Source, req.Value)
	case "check":
		return nil, validateSubscription(req.Value)
	case "getPersonal", "savePersonal", "library", "choose", "save", "remove", "read", "commit", "claim", "restore", "unlink", "auto":
		return profiles(dir, req)
	case "prepare", "attach", "stop":
		engine.Lock()
		defer engine.Unlock()
	default:
		// The VPN extension may outlive the UI process.
		c, err := net.DialTimeout("unix", socket, time.Second)
		if err != nil {
			if req.Action == "status" {
				return reply{"online": false}, nil
			}
			return nil, errors.New("Core offline")
		}
		defer c.Close()
		c.SetDeadline(requestDeadline(req))
		if err = json.NewEncoder(c).Encode(req); err != nil {
			return nil, err
		}
		var r reply
		err = json.NewDecoder(c).Decode(&r)
		return r, err
	}
	switch req.Action {
	case "prepare":
		if engine.prepared {
			return nil, errors.New("Already running")
		}
		home := filepath.Join(dir, "mihomo")
		if err := os.MkdirAll(home, 0700); err != nil {
			return nil, err
		}
		M.SetHomeDir(home)
		current, err := profiles(dir, request{Action: "active"})
		if err != nil {
			return nil, err
		}
		raw, err := profile(current["yaml"].(string))
		if err != nil {
			return nil, err
		}
		raw.Rule = current["personal"].(*personalRules).apply(raw.Rule)
		engine.group = ""
		for _, group := range raw.ProxyGroup {
			if group["type"] == "select" {
				engine.group, _ = group["name"].(string)
				break
			}
		}
		captureLogs()
		cfg, err := config.ParseRawConfig(raw)
		if err != nil {
			return nil, err
		}
		executor.ApplyConfig(cfg, true)
		engine.prepared = true
	case "attach":
		if !engine.prepared || engine.server != nil || fd <= 0 {
			return nil, errors.New("Invalid VPN descriptor")
		}
		os.Remove(socket)
		l, err := net.Listen("unix", socket)
		if err != nil {
			return nil, errors.New("Control socket: " + err.Error())
		}
		tun := listener.GetTunConf()
		tun.Enable, tun.FileDescriptor = true, fd
		device, err := sing_tun.New(tun, tunnel.Tunnel)
		if err != nil {
			l.Close()
			return nil, err
		}
		engine.device = device
		statistic.DefaultManager.ResetStatistic()
		engine.ctx, engine.cancel = context.WithCancel(context.Background())
		engine.server = l
		go serve(l)
	case "stop":
		if engine.server != nil {
			engine.cancel()
			engine.server.Close()
			engine.server = nil
		}
		if engine.device != nil {
			engine.device.Close()
			engine.device = nil
		}
		if engine.prepared {
			statistic.DefaultManager.Range(func(t statistic.Tracker) bool { t.Close(); return true })
			executor.Shutdown()
			engine.prepared = false
		}
	}
	return nil, nil
}

func serve(l net.Listener) {
	for {
		c, err := l.Accept()
		if err != nil {
			return
		}
		go handle(c, l)
	}
}

func requestDeadline(req request) time.Time {
	if req.Action == "fetch" {
		return time.Now().Add(25 * time.Second)
	}
	return time.Now().Add(9 * time.Second)
}

func handle(c net.Conn, l net.Listener) {
	defer c.Close()
	c.SetDeadline(time.Now().Add(9 * time.Second))
	var req request
	if json.NewDecoder(io.LimitReader(c, 16384)).Decode(&req) != nil {
		return
	}
	engine.RLock()
	if engine.server != l {
		engine.RUnlock()
		return
	}
	var r reply
	var err error
	if req.Action == "fetch" {
		ctx, group := engine.ctx, engine.group
		engine.RUnlock()
		c.SetDeadline(requestDeadline(req))
		r, err = fetchThroughCore(ctx, req.Source, group)
	} else {
		defer engine.RUnlock()
		r, err = control(req)
	}
	if err != nil {
		r = reply{"error": strings.TrimSpace(err.Error())}
	}
	if r == nil {
		r = reply{}
	}
	json.NewEncoder(c).Encode(r)
}
