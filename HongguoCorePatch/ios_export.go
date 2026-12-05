package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"context"
	"io/fs"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"sync"
	"time"
)

// iOS in-process entry points for HongguoCoreBridge.swift.
//
// The desktop/Android main() keeps its CLI semantics; this file builds the same
// local HTTP service into a static library and exposes a tiny C API instead of
// starting from argv.

var iosCore struct {
	sync.Mutex
	cancel   context.CancelFunc
	server   *http.Server
	listener net.Listener
	port     int
}

//export HongguoCoreStart
func HongguoCoreStart(port C.int, dataDir *C.char) C.int {
	dir := ""
	if dataDir != nil {
		dir = C.GoString(dataDir)
	}
	if dir == "" {
		dir = defaultLibraryDir()
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return -1
	}
	// Keep MiniReel/ffmpeg scratch files inside the app container; /tmp is not
	// guaranteed to be writable for the lifetime of an iOS process.
	_ = os.Setenv("MINIREEL_CACHE_DIR", filepath.Join(dir, "minireel"))

	iosCore.Lock()
	defer iosCore.Unlock()
	if iosCore.port > 0 {
		return C.int(iosCore.port)
	}

	root, err := fs.Sub(uiFiles, "ui")
	if err != nil {
		return -2
	}
	library, err := newLibraryStore(dir)
	if err != nil {
		return -3
	}
	ctx, cancel := context.WithCancel(context.Background())
	s := &server{
		startedAt:            time.Now().UTC(),
		hongguo:              newHongguoClient(),
		radar:                newRadarService(dir, nil),
		announcementsService: newAnnouncementService(nil),
		libraryStore:         library,
	}
	cleanup := func() {
		cancel()
		iosCore.cancel = nil
		iosCore.server = nil
		iosCore.listener = nil
		iosCore.port = 0
	}
	if profile, e := newNativeProfileService(dir); e == nil {
		defaultNativeProfile.Store(profile)
		profile.check()
		cleanup = func() {
			defaultNativeProfile.Store(nil)
			closeCtx, stop := context.WithTimeout(context.Background(), 35*time.Second)
			defer stop()
			_ = profile.close(closeCtx)
			cancel()
			iosCore.cancel = nil
			iosCore.server = nil
			iosCore.listener = nil
			iosCore.port = 0
		}
	}
	s.repair = newPlaybackRepairService(dir)
	defaultPlaybackRepair.Store(s.repair)
	s.repair.check()
	s.watchStatisticsStore = &watchStatisticsStore{dir: dir}
	s.numberInputs = newNumberInputManager()
	s.phoneSearches = newPhoneSearchManager(dir)
	s.searchHistoryStore, _ = newSearchHistoryStore(dir)
	s.accounts, err = newAccountManager(dir, library, s.hongguo)
	if err != nil {
		cleanup()
		return -4
	}
	go s.accounts.run(ctx)
	_ = ensureMiniReelRoot()

	mux := http.NewServeMux()
	registerRoutes(mux, s, root)

	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		cleanup()
		return -5
	}
	httpServer := &http.Server{Handler: s.withCORS(mux), ReadHeaderTimeout: 10 * time.Second}
	iosCore.cancel = cleanup
	iosCore.server = httpServer
	iosCore.listener = listener
	iosCore.port = listener.Addr().(*net.TCPAddr).Port
	go func() {
		_ = httpServer.Serve(listener)
	}()
	return C.int(iosCore.port)
}

//export HongguoCoreStop
func HongguoCoreStop() {
	iosCore.Lock()
	defer iosCore.Unlock()
	if iosCore.server != nil {
		_ = iosCore.server.Close()
	}
	if iosCore.cancel != nil {
		iosCore.cancel()
	}
	iosCore.server = nil
	iosCore.listener = nil
	iosCore.port = 0
}

// registerRoutes mirrors the CLI mux. Keeping it here lets the C-archive use
// exactly the same handlers without starting a second process.
func registerRoutes(mux *http.ServeMux, s *server, root fs.FS) {
	mux.HandleFunc("/api/v1/health", s.health)
	mux.HandleFunc("/api/v1/status", s.status)
	mux.HandleFunc("/api/v1/announcements", s.announcements)
	mux.HandleFunc("/api/v1/library", s.library)
	mux.HandleFunc("/api/v1/watch-statistics", s.watchStatistics)
	mux.HandleFunc("/api/v1/account", s.account)
	mux.HandleFunc("/api/v1/account/", s.account)
	mux.HandleFunc("/api/v1/number-input", s.numberInput)
	mux.HandleFunc("/api/v1/search/phone", s.phoneSearch)
	mux.HandleFunc("/api/v1/search-history", s.searchHistory)
	mux.HandleFunc("/api/v1/category", s.category)
	mux.HandleFunc("/api/v1/Category", s.category)
	mux.HandleFunc("/api/v1/rank", s.rank)
	mux.HandleFunc("/api/v1/Rank", s.rank)
	mux.HandleFunc("/api/v1/radar", s.radarSnapshot)
	mux.HandleFunc("/api/v1/series/detail", s.seriesDetail)
	mux.HandleFunc("/api/v1/SeriesDetail", s.seriesDetail)
	mux.HandleFunc("/api/v1/series/next-season", s.nextSeason)
	mux.HandleFunc("/api/v1/series/seasons", s.seriesSeasons)
	mux.HandleFunc("/api/v1/search", s.search)
	mux.HandleFunc("/api/v1/search/suggestions", s.searchSuggestions)
	mux.HandleFunc("/api/v1/search/discovery", s.searchDiscovery)
	mux.HandleFunc("/api/v1/actors/works", s.actorWorks)
	mux.HandleFunc("/api/v1/lists/", s.lists)
	mux.HandleFunc("/api/v1/follow", s.follow)
	mux.HandleFunc("/api/v1/notifications", s.notifications)
	mux.HandleFunc("/api/v1/reservation", s.reservation)
	mux.HandleFunc("/api/v1/comments", s.discussion)
	mux.HandleFunc("/api/v1/danmaku", s.discussion)
	mux.HandleFunc("/api/v1/replies", s.discussion)
	mux.HandleFunc("/api/v1/player/action", s.playerAction)
	mux.HandleFunc("/api/v1/player/stats", s.engagement)
	mux.HandleFunc("/api/v1/player/diagnostics", s.playbackDiagnostics)
	mux.HandleFunc("/api/v1/Search", s.search)
	mux.HandleFunc("/api/v1/play/info", s.playInfo)
	mux.HandleFunc("/api/v1/PlayInfo", s.playInfo)
	mux.HandleFunc("/api/v1/playback/repair", s.playbackRepair)
	mux.HandleFunc("/api/v1/playback/custom-device", s.playbackCustomDevice)
	mux.HandleFunc("/minireel-proxy/resolve", handleMiniReelResolve)
	mux.HandleFunc("/minireel-proxy/media/", handleMiniReelMedia)
	mux.Handle("/", serveUI(root))
}
