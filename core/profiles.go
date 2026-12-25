package main

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

type updateOptions struct {
	TrustedHosts []string `json:"trustedHosts,omitempty"`
	Select       bool     `json:"select,omitempty"`
	Auto         bool     `json:"auto"`
	NodesOnly    bool     `json:"nodesOnly"`
	Revision     string   `json:"revision"`
	Route        string   `json:"route"`
}

type item struct {
	Personal *personalRules `json:"personalRules,omitempty"`
	Name     string         `json:"name"`
	Source   string         `json:"source"`
	YAML     string         `json:"yaml"`
	updateOptions
	Updated int64  `json:"updated,omitempty"`
	Attempt int64  `json:"attempt,omitempty"`
	Backup  string `json:"backup,omitempty"`
}

type library struct {
	Active string `json:"active"`
	Items  []item `json:"items"`
}

var libraryLock sync.Mutex

const direct = "mode: rule\ndns:\n  nameserver: [223.5.5.5, 119.29.29.29]\nrules:\n  - MATCH,DIRECT\n"
const maxProfile = 4 << 20

func (p item) due(now int64) bool {
	return p.Auto && p.Source != "" && (p.Updated == 0 || now-p.Updated >= 86400) && (p.Attempt == 0 || now-p.Attempt >= 3600)
}

func profiles(dir string, req request) (reply, error) {
	libraryLock.Lock()
	defer libraryLock.Unlock()
	// The VPN extension and the UI can both refresh the same library.
	path := filepath.Join(dir, "profiles.json")
	lock, err := os.OpenFile(path+".lock", os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		return nil, err
	}
	defer lock.Close()
	if err = syscall.Flock(int(lock.Fd()), syscall.LOCK_EX); err != nil {
		return nil, err
	}
	var lib library
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		lib = library{"DIRECT", []item{{Name: "DIRECT", YAML: direct}}}
	} else if err != nil {
		return nil, err
	} else if err = json.Unmarshal(data, &lib); err != nil {
		return nil, err
	}
	now := time.Now().Unix()
	name := strings.TrimSpace(req.Group)
	if req.Action == "active" {
		name = lib.Active
	}
	index := slices.IndexFunc(lib.Items, func(p item) bool { return p.Name == name })
	if index < 0 && req.Action != "save" && req.Action != "library" && req.Action != "commit" {
		return nil, errors.New("Missing profile")
	}
	var current item
	if index >= 0 {
		current = lib.Items[index]
	}
	stamp := strconv.FormatInt(time.Now().UnixNano(), 10)
	switch req.Action {
	case "active":
		return reply{"yaml": current.YAML, "personal": current.Personal}, nil
	case "getPersonal":
		return reply{"ruleText": current.Personal.text(), "options": updateOptions{Revision: current.Revision}}, nil
	case "savePersonal":
		if index <= 0 || current.Revision != req.Options.Revision {
			return nil, errors.New("Profile changed")
		}
		patch, err := parsePersonal(req.Value)
		if err != nil {
			return nil, err
		}
		lib.Items[index].Personal = patch
		lib.Items[index].Revision = stamp
	case "read":
		return reply{"yaml": current.YAML, "source": current.Source, "options": current.updateOptions}, nil
	case "claim":
		if !current.due(now) || req.Options.Revision != current.Revision {
			return reply{"claimed": false}, nil
		}
		lib.Items[index].Attempt = now
	case "commit":
		if name == "" || name == "DIRECT" || !validSource(req.Source) || req.Options.Revision != current.Revision || (index < 0 && req.Options.NodesOnly) {
			return nil, errors.New("Profile changed")
		}
		text := req.Value
		if req.Options.NodesOnly {
			text, err = refreshNodes(current.YAML, text)
			if err != nil {
				return nil, err
			}
		}
		if err = validateSubscription(text); err != nil {
			return nil, err
		}
		next := item{Personal: current.Personal, Name: name, Source: req.Source, YAML: text, updateOptions: req.Options, Updated: now, Backup: current.Backup}
		if current.YAML != text {
			next.Backup = current.YAML
		}
		next.Revision = stamp
		next.Select = false
		if index < 0 {
			lib.Items = append(lib.Items, next)
			if req.Options.Select {
				lib.Active = name
			}
		} else {
			lib.Items[index] = next
		}
	case "save":
		if name == "" || name == "DIRECT" || len(req.Value) > maxProfile || req.Source != "" {
			return nil, errors.New("Invalid profile")
		}
		if _, err = profile(req.Value); err != nil {
			return nil, err
		}
		p := item{Personal: current.Personal, Name: name, YAML: req.Value, updateOptions: updateOptions{Revision: stamp}}
		if index < 0 {
			lib.Items = append(lib.Items, p)
		} else {
			lib.Items[index] = p
		}
		lib.Active = name
	case "restore", "unlink", "auto":
		if index <= 0 || current.Source == "" {
			return nil, errors.New("Invalid profile")
		}
		p := &lib.Items[index]
		switch req.Action {
		case "restore":
			if p.Backup == "" {
				return nil, errors.New("Missing backup")
			}
			p.YAML, p.Backup = p.Backup, ""
			p.Auto = false
			p.Updated, p.Attempt = 0, 0
			p.Route = ""
		case "unlink":
			p.Source, p.Backup = "", ""
			p.Updated, p.Attempt = 0, 0
			p.updateOptions = updateOptions{}
		case "auto":
			p.Auto = !p.Auto
			p.Attempt = 0
		}
		p.Revision = stamp
	case "choose":
		lib.Active = name
	case "remove":
		if index <= 0 {
			return nil, errors.New("Invalid profile")
		}
		lib.Items = slices.Delete(lib.Items, index, index+1)
		if lib.Active == name {
			lib.Active = "DIRECT"
		}
	case "library":
	default:
		return nil, errors.New("Unknown profile action")
	}
	if req.Action != "library" {
		data, err = json.Marshal(lib)
		if err != nil {
			return nil, err
		}
		if err = os.WriteFile(path+".tmp", data, 0600); err != nil {
			return nil, err
		}
		if err = os.Rename(path+".tmp", path); err != nil {
			return nil, err
		}
	}
	if req.Action == "claim" {
		return reply{"claimed": true, "source": current.Source, "options": current.updateOptions}, nil
	}
	rows := []reply{}
	for _, p := range lib.Items {
		rows = append(rows, reply{"name": p.Name, "remote": p.Source != "", "auto": p.Auto, "nodesOnly": p.NodesOnly, "updated": p.Updated, "attempt": p.Attempt, "backup": p.Backup != "", "route": p.Route, "revision": p.Revision, "due": p.due(now)})
	}
	return reply{"active": lib.Active, "profiles": rows}, nil
}
