package main

import (
	"context"
	"errors"
	"fmt"
	"regexp"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/metacubex/mihomo/adapter/outboundgroup"
	"github.com/metacubex/mihomo/component/profile/cachefile"
	"github.com/metacubex/mihomo/log"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

var events struct {
	sync.Mutex
	sync.Once
	items []string
}

func captureLogs() {
	events.Lock()
	events.items = nil
	events.Unlock()
	events.Do(func() {
		source := log.Subscribe()
		url := regexp.MustCompile(`(?i)[a-z]+://\S+`)
		go func() {
			for event := range source {
				if event.LogLevel < log.INFO {
					continue
				}
				line := time.Now().Format("15:04:05") + "  " + event.Type() + "  " + url.ReplaceAllString(event.Payload, "[URL]")
				events.Lock()
				events.items = append(events.items, line)
				if len(events.items) > 120 {
					events.items = events.items[1:]
				}
				events.Unlock()
			}
		}()
	})
}

func control(req request) (reply, error) {
	stats := statistic.DefaultManager
	switch req.Action {
	case "status":
		up, down := stats.Now()
		sent, received := stats.Total()
		count := 0
		stats.Range(func(t statistic.Tracker) bool { count++; return true })
		return reply{"online": true, "mode": tunnel.Mode().String(), "up": up, "down": down, "sent": sent, "received": received, "count": count}, nil
	case "mode":
		m, ok := tunnel.ModeMapping[req.Value]
		if !ok {
			return nil, errors.New("Unknown mode")
		}
		tunnel.SetMode(m)
		return reply{"mode": tunnel.Mode().String()}, nil
	case "groups":
		groups := []reply{}
		for name, p := range tunnel.Proxies() {
			g, ok := p.Adapter().(outboundgroup.ProxyGroup)
			if !ok || g.Hidden() {
				continue
			}
			_, canSelect := g.(outboundgroup.SelectAble)
			names := []string{}
			for _, node := range g.Proxies() {
				names = append(names, node.Name())
			}
			groups = append(groups, reply{"name": name, "kind": p.Type().String(), "now": g.Now(), "nodes": names, "selectable": canSelect})
		}
		slices.SortFunc(groups, func(a, b reply) int { return strings.Compare(a["name"].(string), b["name"].(string)) })
		return reply{"groups": groups}, nil
	case "select", "delay":
		p := tunnel.Proxies()[req.Group]
		if p == nil {
			return nil, errors.New("Group unavailable")
		}
		if req.Action == "select" {
			s, ok := p.Adapter().(outboundgroup.SelectAble)
			if !ok {
				return nil, errors.New("Automatic group")
			}
			if err := s.Set(req.Value); err != nil {
				return nil, err
			}
			cachefile.Cache().SetSelected(req.Group, req.Value)
			return nil, nil
		}
		g, ok := p.Adapter().(outboundgroup.ProxyGroup)
		if !ok {
			return nil, errors.New("Invalid group")
		}
		for _, node := range g.Proxies() {
			if node.Name() == req.Value {
				ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
				defer cancel()
				delay, err := node.URLTest(ctx, "https://connectivitycheck.platform.hicloud.com/generate_204", nil)
				if err != nil || delay == 0 {
					if err != nil {
						log.Warnln("Latency test failed: %s", failureKind(err))
					}
					return nil, errors.New("Latency test failed")
				}
				return reply{"delay": delay}, nil
			}
		}
		return nil, errors.New("Node unavailable")
	case "rules":
		rows := []string{}
		for _, rule := range tunnel.Rules() {
			line := fmt.Sprintf("%s  %s  →  %s", rule.RuleType().String(), rule.Payload(), rule.Adapter())
			if strings.Contains(strings.ToLower(line), strings.ToLower(req.Value)) {
				rows = append(rows, line)
			}
		}
		return reply{"rows": rows}, nil
	case "connections":
		rows := []reply{}
		stats.Range(func(t statistic.Tracker) bool {
			i := t.Info()
			rows = append(rows, reply{"id": t.ID(), "host": i.Metadata.RemoteAddress(), "route": i.Metadata.NetWork.String() + " · " + i.Rule + " · " + strings.Join(i.Chain, " → "), "bytes": i.UploadTotal.Load() + i.DownloadTotal.Load()})
			return true
		})
		slices.SortFunc(rows, func(a, b reply) int { return strings.Compare(a["id"].(string), b["id"].(string)) })
		return reply{"connections": rows}, nil
	case "close":
		if c := stats.Get(req.Value); c != nil {
			return nil, c.Close()
		}
	case "logs":
		events.Lock()
		defer events.Unlock()
		rows := append([]string{}, events.items...)
		slices.Reverse(rows)
		return reply{"rows": rows}, nil
	default:
		return nil, errors.New("Unknown action")
	}
	return nil, nil
}

func failureKind(err error) string {
	message := strings.ToLower(err.Error())
	for _, reason := range []string{"no such host", "dns", "resolve", "certificate", "handshake", "refused", "reset by peer", "network is unreachable", "permission denied", "operation not permitted", "timeout", "deadline", "eof"} {
		if strings.Contains(message, reason) {
			return reason
		}
	}
	return fmt.Sprintf("%T", err)
}
