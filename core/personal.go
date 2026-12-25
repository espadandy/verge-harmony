package main

import (
	"errors"
	"io"
	"strings"

	"go.yaml.in/yaml/v3"
)

type personalRules struct {
	Prepend []string `json:"prepend" yaml:"prepend"`
	Append  []string `json:"append" yaml:"append"`
	Delete  []string `json:"delete" yaml:"delete"`
}

func parsePersonal(text string) (*personalRules, error) {
	if strings.TrimSpace(text) == "" {
		return nil, nil
	}
	invalid := errors.New("Invalid personal rules")
	var patch personalRules
	decoder := yaml.NewDecoder(strings.NewReader(text))
	decoder.KnownFields(true)
	if decoder.Decode(&patch) != nil || decoder.Decode(new(any)) != io.EOF {
		return nil, invalid
	}
	if len(patch.Prepend)+len(patch.Append)+len(patch.Delete) == 0 {
		return nil, nil
	}
	for _, list := range [][]string{patch.Prepend, patch.Append, patch.Delete} {
		for i, rule := range list {
			fields := strings.Split(rule, ",")
			if len(fields) != 3 {
				return nil, invalid
			}
			for j := range fields {
				fields[j] = strings.TrimSpace(fields[j])
			}
			switch fields[0] {
			case "DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD":
			default:
				return nil, invalid
			}
			if fields[1] == "" || strings.ContainsAny(fields[1], " \t\r\n") || (fields[2] != "DIRECT" && fields[2] != "REJECT") {
				return nil, invalid
			}
			list[i] = strings.Join(fields, ",")
		}
	}
	return &patch, nil
}

func (p *personalRules) apply(base []string) []string {
	if p == nil {
		return base
	}
	out := make([]string, 0, len(base)+len(p.Prepend)+len(p.Append))
	overrides := make(map[string]bool)
	add := func(list []string) {
		for _, line := range list {
			if !overrides[line] {
				out = append(out, line)
				overrides[line] = true
			}
		}
	}
	add(p.Prepend)
	for _, line := range p.Delete {
		overrides[line] = true
	}
	for _, line := range base {
		if !overrides[line] {
			out = append(out, line)
		}
	}
	if len(p.Append) > 0 {
		for _, line := range base {
			overrides[line] = true
		}
		add(p.Append)
	}
	return out
}

func (p *personalRules) text() string {
	if p == nil {
		return ""
	}
	data, _ := yaml.Marshal(p)
	return string(data)
}
