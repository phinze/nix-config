package main

import (
	"context"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
)

// `rig __window METHOD PATH [BODY]` answers one of rig serve's web window
// requests in this process and prints the reply. It lets a program on this
// host, running as this user, do what the window does (read a rig's pages,
// leave and send comments) through the same handlers, with nothing listening.
//
// This file isn't in the rig repo. nix-config adds it to a private build of
// rig that only the Rex block (rex-pages.lua) runs. It hooks in from init so
// no file of rig's has to be patched.
func init() {
	if len(os.Args) < 2 || os.Args[1] != "__window" {
		return
	}
	code, err := runWindow(os.Args[2:], os.Stdout)
	if err != nil {
		fmt.Fprintf(os.Stderr, "rig __window: %v\n", err)
	}
	os.Exit(code)
}

func runWindow(args []string, out io.Writer) (int, error) {
	if len(args) < 2 || len(args) > 3 {
		return 2, fmt.Errorf("usage: rig __window METHOD PATH [BODY]")
	}
	captureRemoteEnv()
	var err error
	if preferredBackend, err = defaultBackend(); err != nil {
		return 2, err
	}
	sock, err := rectoSocketPath(false)
	if err != nil {
		return 2, err
	}
	h := http.NewServeMux()
	newServeWeb(sock).mount(h, newServeGate(nil, nil, true))
	var body io.Reader
	if len(args) == 3 {
		body = strings.NewReader(args[2])
	}
	// The gate admits this the way it admits a request the live serve already
	// let in: the caller is this process, not a network peer.
	ctx := context.WithValue(context.Background(), trustedPeerKey{}, whoisIdentity{Node: loopbackPlace})
	req, err := http.NewRequestWithContext(ctx, args[0], args[1], body)
	if err != nil {
		return 2, err
	}
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if _, err := io.Copy(out, rec.Body); err != nil {
		return 2, err
	}
	if rec.Code >= 400 {
		return 1, fmt.Errorf("%s %s: %d", args[0], args[1], rec.Code)
	}
	return 0, nil
}
