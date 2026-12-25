package main

import (
	"context"
	"crypto/tls"
	"errors"
	"io"
	"net"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/component/ca"
	"github.com/metacubex/mihomo/listener/inner"
	"github.com/metacubex/mihomo/tunnel"
	"go.yaml.in/yaml/v3"
)

const maxSubscription = 8 << 20

var invalidSubscription = errors.New("Invalid subscription")

func validSource(source string) bool {
	u, err := url.Parse(source)
	return err == nil && u.Scheme == "https" && u.Hostname() != "" && u.User == nil && u.Fragment == "" && len(source) <= 8192
}

var redirectHost = regexp.MustCompile(`^[a-zA-Z0-9.-]+(:[0-9]{1,5})?$`)

func redirectTarget(source, location string) (reply, error) {
	blocked := errors.New("Redirect blocked")
	if !validSource(source) || location == "" || len(location) > 8192 || strings.ContainsAny(location, "\\\r\n\t") {
		return nil, blocked
	}
	base, _ := url.Parse(source)
	next, err := base.Parse(location)
	if err != nil || !redirectHost.MatchString(next.Host) || !validSource(next.String()) || next.Opaque != "" || next.String() == source {
		return nil, blocked
	}
	return reply{"source": next.String(), "host": strings.ToLower(next.Host)}, nil
}

func fetchThroughCore(ctx context.Context, source, group string) (reply, error) {
	if !validSource(source) {
		return nil, invalidSubscription
	}
	transport := &http.Transport{
		TLSClientConfig:   &tls.Config{RootCAs: ca.GetCertPool()},
		DisableKeepAlives: true,
		DialContext: func(_ context.Context, _, address string) (net.Conn, error) {
			return inner.HandleTcp(tunnel.Tunnel, address, group)
		},
	}
	client := &http.Client{
		Transport: transport, Timeout: 20 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, source, nil)
	if err != nil {
		return nil, invalidSubscription
	}
	req.Header.Set("User-Agent", "clash-verge/v2.6.0-rc")
	res, err := client.Do(req)
	if err != nil {
		return nil, errors.New("Core " + failureKind(err))
	}
	defer res.Body.Close()
	switch res.StatusCode {
	case 301, 302, 303, 307, 308:
		return reply{"redirect": res.Header.Get("Location")}, nil
	}
	if res.StatusCode != http.StatusOK {
		return nil, errors.New("HTTP " + strconv.Itoa(res.StatusCode))
	}
	body, err := io.ReadAll(io.LimitReader(res.Body, maxSubscription+1))
	if err != nil || len(body) > maxSubscription {
		return nil, invalidSubscription
	}
	return reply{"yaml": strings.TrimPrefix(string(body), "\ufeff")}, nil
}

func validateSubscription(text string) error {
	if len(text) > maxSubscription {
		return invalidSubscription
	}
	raw, err := profile(text)
	if err != nil || len(raw.Proxy)+len(raw.ProxyProvider) == 0 {
		return invalidSubscription
	}
	names := map[string]bool{"DIRECT": true, "REJECT": true, "REJECT-DROP": true, "PASS": true, "PASS-RULE": true, "COMPATIBLE": true}
	for _, mapping := range raw.Proxy {
		p, err := adapter.ParseProxy(mapping, adapter.WithTunnelForAPI(tunnel.Tunnel))
		if err != nil {
			return invalidSubscription
		}
		name := p.Name()
		p.Close()
		if name == "" || names[name] {
			return invalidSubscription
		}
		names[name] = true
	}
	for _, group := range raw.ProxyGroup {
		name, _ := group["name"].(string)
		if name == "" || names[name] || group["type"] == nil {
			return invalidSubscription
		}
		names[name] = true
	}
	for _, group := range raw.ProxyGroup {
		nodes, _ := group["proxies"].([]any)
		for _, node := range nodes {
			name, _ := node.(string)
			if !names[name] {
				return invalidSubscription
			}
		}
	}
	return nil
}

// A linked local profile owns its DNS, offline rule files and routing policy.
func refreshNodes(local, downloaded string) (string, error) {
	var base, next map[string]any
	if yaml.Unmarshal([]byte(local), &base) != nil || yaml.Unmarshal([]byte(downloaded), &next) != nil || base == nil {
		return "", invalidSubscription
	}
	nodes, _ := next["proxies"].([]any)
	if len(nodes) == 0 || next["proxy-providers"] != nil || base["proxy-providers"] != nil {
		return "", invalidSubscription
	}
	base["proxies"] = nodes
	groups, _ := base["proxy-groups"].([]any)
	newGroups, _ := next["proxy-groups"].([]any)
	byName := map[string][]any{}
	for _, v := range newGroups {
		g, _ := v.(map[string]any)
		key, _ := g["name"].(string)
		byName[key], _ = g["proxies"].([]any)
	}
	for _, v := range groups {
		g, _ := v.(map[string]any)
		key, _ := g["name"].(string)
		old, _ := g["proxies"].([]any)
		if len(old) == 0 {
			continue
		}
		members := byName[key]
		if len(members) == 0 {
			return "", invalidSubscription
		}
		if g["type"] == "select" {
			available := make(map[string]bool, len(members))
			for _, member := range members {
				if name, ok := member.(string); ok {
					available[name] = true
				}
			}
			ordered := make([]any, 0, len(members))
			for _, list := range [][]any{old, members} {
				for _, member := range list {
					if name, ok := member.(string); ok && available[name] {
						ordered = append(ordered, name)
						delete(available, name)
					}
				}
			}
			members = ordered
		}
		g["proxies"] = members
	}
	data, err := yaml.Marshal(base)
	if err != nil {
		return "", invalidSubscription
	}
	return string(data), nil
}
