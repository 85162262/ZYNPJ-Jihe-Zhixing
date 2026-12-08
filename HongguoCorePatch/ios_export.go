package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"context"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"log"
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

var iosLogOnce sync.Once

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
		log.Printf("hongguo core: already running on 127.0.0.1:%d", iosCore.port)
		return C.int(iosCore.port)
	}
	// 2.1.36：核心日志也落盘。iOS 上看不到 stderr，出问题只能靠猜；
	// 记下真实绑定端口、Serve 退出原因和重绑结果，日志页可直接读。
	// 只装一次，避免 restart 时 MultiWriter 层层叠加。
	iosLogOnce.Do(func() {
		if f, e := os.OpenFile(filepath.Join(dir, "core.log"), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600); e == nil {
			log.SetOutput(io.MultiWriter(os.Stderr, f))
		}
	})
	log.Printf("hongguo core: start requested, dataDir=%s", dir)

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
	log.Printf("hongguo core: listening on 127.0.0.1:%d", iosCore.port)
	// 2.1.36：`http.Server.Serve` 返回时会顺手关掉 listener；iOS 上 fd 紧张 /
	// 瞬时 accept 错误都可能让它提前退出，之后 Swift 仍拿着旧端口，红果就
	// 永远“核心运行中但连不上”。这里改成监督循环：非主动关闭就原端口重绑。
	go func() {
		for {
			serveErr := httpServer.Serve(listener)
			if serveErr == nil || errors.Is(serveErr, http.ErrServerClosed) {
				log.Printf("hongguo core: serve stopped: %v", serveErr)
				return
			}
			iosCore.Lock()
			currentPort := iosCore.port
			stillCurrent := iosCore.server == httpServer
			iosCore.Unlock()
			if !stillCurrent {
				return
			}
			log.Printf("hongguo core: serve error: %v; rebinding 127.0.0.1:%d", serveErr, currentPort)
			rebound := false
			for attempt := 0; attempt < 5; attempt++ {
				time.Sleep(time.Duration(attempt+1) * 200 * time.Millisecond)
				nl, e := net.Listen("tcp4", fmt.Sprintf("127.0.0.1:%d", currentPort))
				if e != nil {
					log.Printf("hongguo core: rebind attempt %d failed: %v", attempt+1, e)
					continue
				}
				// 绑定成功后再确认一次：Stop 可能刚好在睡眠期间把核心关了，
				// 那时不能再把这个新 listener 拿去 Serve（否则 Stop 之后还有端口在服务）。
				iosCore.Lock()
				still := iosCore.server == httpServer
				if still {
					iosCore.listener = nl
				}
				iosCore.Unlock()
				if !still {
					_ = nl.Close()
					log.Printf("hongguo core: stop raced with rebind, aborted")
					return
				}
				listener = nl
				log.Printf("hongguo core: rebound on 127.0.0.1:%d", currentPort)
				rebound = true
				break
			}
			if !rebound {
				log.Printf("hongguo core: rebind failed, core stays down")
				return
			}
		}
	}()
	return C.int(iosCore.port)
}

//export HongguoCoreStop
func HongguoCoreStop() {
	iosCore.Lock()
	defer iosCore.Unlock()
	log.Printf("hongguo core: stop requested (port=%d)", iosCore.port)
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
