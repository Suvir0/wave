import Foundation

/// Runs inside Tidal's page. Reads player state and dispatches Tidal's own playback actions.
/// It never reads the account token or stream addresses.
enum Bridge {
    static let binding = "waveEvent"
    static let script = #"""
    (() => {
      if (window !== window.top) return;
      if (window.__wave && window.__wave.stop) window.__wave.stop(); // replace the copy left by an earlier run
      let stopped = false, unsubscribe = null, store = null, lastPlayer = '', lastQueue = null, lastItems = null, lastCount = 0, started = null, late = [], extra = 0, pending = null;
      const send = m => { if (typeof window.waveEvent === 'function') window.waveEvent(JSON.stringify(m)); };
      const find = () => {
        if (!document.body) return null;
        const seen = new Set();
        for (const el of document.body.querySelectorAll('*')) {
          const k = Object.keys(el).find(k => k.startsWith('__reactFiber'));
          for (let f = k && el[k]; f && !seen.has(f); f = f.return) {
            seen.add(f);
            const s = f.memoizedProps && f.memoizedProps.store;
            if (s && s.dispatch && s.getState) { const g = s.getState(); if (g.playbackControls && g.playQueue) return s; }
          }
        }
        return null;
      };
      const track = (s, id) => {
        const m = s.content.mediaItems[id], t = m && m.item;
        if (!t) return { id: String(id), title: '', artist: '', duration: 0 };
        const a = t.artists || (t.artist ? [t.artist] : []);
        return { id: String(id), title: t.title + (t.version ? ` (${t.version})` : ''), artist: a.map(x => x.name).join(', '),
          artistID: a[0] ? String(a[0].id) : null, album: t.album ? t.album.title : '', albumID: t.album ? String(t.album.id) : null,
          cover: t.album ? t.album.cover : null, duration: t.duration || 0, explicit: !!t.explicit };
      };
      const loaded = id => !!store.getState().content.mediaItems[id];
      const asked = new Map();
      // Tidal can only play songs it has loaded, and queueing one it hasn't does nothing.
      const load = id => {
        if (loaded(id) || Date.now() - (asked.get(id) || 0) < 5000) return;
        asked.set(id, Date.now()); d('content/LOAD_SINGLE_MEDIA_ITEM', { id: Number(id), itemType: 'track' });
      };
      let turn = 0;
      /// Runs `then` once the song is loaded, unless another song is asked for first.
      const ready = (id, then) => {
        const mine = ++turn; let off = null, late = null;
        const settle = ok => {
          if (off) off(); clearTimeout(late);
          if (mine !== turn || stopped) return;
          if (ok) then(); else { pending = null; send({ type: 'failed', id: String(id) }); }
        };
        if (loaded(id)) return settle(true);
        // Waits for Tidal's own change event. Its window is hidden, and timers there run up to a second late.
        off = store.subscribe(() => { if (mine !== turn) settle(false); else if (loaded(id)) settle(true); });
        late = setTimeout(() => settle(false), 8000); load(id);
      };
      const emit = force => {
        const s = store.getState(), p = s.playbackControls, q = s.playQueue, x = p.playbackContext || {};
        for (let i = -1; i < 4; i++) { const e = q.elements[q.currentIndex + i]; if (e) load(e.mediaItemId); }
        const count = s.content.mediaItems === lastItems && q.elements === lastQueue ? lastCount : q.elements.reduce((n, e) => n + (s.content.mediaItems[e.mediaItemId] ? 1 : 0), 0);
        if (force || q.elements !== lastQueue || count !== lastCount) {
          lastQueue = q.elements;
          send({ type: 'queue', items: q.elements.map(e => ({ uid: String(e.uid), track: track(s, e.mediaItemId) })) });
        }
        lastItems = s.content.mediaItems; lastCount = count;
        const id = p.mediaProduct && p.mediaProduct.productId;
        const m = { type: 'player', signedIn: !!(s.session && s.session.userId), state: p.playbackState, index: q.currentIndex, time: p.latestCurrentTime || 0,
          syncedAt: p.latestCurrentTimeSyncTimestamp || 0, duration: x.actualDuration || 0, volume: p.volume, muted: !!p.muted,
          shuffled: !!q.shuffleModeEnabled, repeat: q.repeatMode || 0, tier: x.actualAudioQuality, codec: x.codec, bitDepth: x.bitDepth,
          sampleRate: x.sampleRate, preview: x.actualAssetPresentation === 'PREVIEW', liked: ((s.favorites && s.favorites.tracks) || []).some(t => String(t) === String(id)) };
        const text = JSON.stringify(m);
        if (force || text !== lastPlayer) { lastPlayer = text; send(m); }
      };
      const d = (type, payload) => store.dispatch(payload === undefined ? { type } : { type, payload });
      const append = ids => {
        const q = store.getState().playQueue, first = new Set(started);
        if (!q.elements.some(e => first.has(e.uid))) return;
        d('playQueue/APPEND_ELEMENTS', { elements: ids.map(id => ({ context: { id: null, type: 'UNKNOWN' }, mediaItemId: Number(id), priority: 'priority_none', uid: `pq__wave${Date.now()}__${++extra}` })) });
      };
      const start = (ids, index) => {
        const mine = pending = { ids, quiet: false };
        ready(ids[index], () => {
          pending = null;
          d('playQueue/ADD_NOW', { context: { id: null, type: 'UNKNOWN' }, mediaItemIds: ids.map(Number), fromIndex: index, overwritePlayQueue: true });
          started = store.getState().playQueue.elements.map(e => e.uid);
          // A new list leaves shuffle switched on but its songs in order, so switch it off and on.
          if (store.getState().playQueue.shuffleModeEnabled) { d('playQueue/TOGGLE_SHUFFLE'); d('playQueue/TOGGLE_SHUFFLE'); }
          if (late.length) { append(late); late = []; }
          d(mine.quiet ? 'playbackControls/PAUSE' : 'playbackControls/PLAY');
        });
      };
      const cmd = {
        play: () => { if (pending) pending.quiet = false; else d('playbackControls/PLAY'); },
        pause: () => { if (pending) pending.quiet = true; d('playbackControls/PAUSE'); },
        next: () => d('playbackControls/SKIP_NEXT'), previous: () => d('playbackControls/SKIP_PREVIOUS'),
        seek: t => d('playbackControls/SEEK', t),
        volume: v => d('playbackControls/SET_VOLUME', { volume: v }),
        shuffle: () => d('playQueue/TOGGLE_SHUFFLE'), repeat: r => d('playQueue/SET_REPEAT_MODE', r),
        move: ([a, b]) => d('playQueue/MOVE_TRACK', { fromIndex: a, toIndex: b > a ? b + 1 : b }), remove: uid => {
          const e = store.getState().playQueue.elements.find(e => String(e.uid) === uid); if (e) d('playQueue/REMOVE_ELEMENT', { uid: e.uid }); },
        trim: () => { const q = store.getState().playQueue; for (const e of q.elements.slice(q.currentIndex + 1)) d('playQueue/REMOVE_ELEMENT', { uid: e.uid }); },
        jump: ({ index, id }) => {
          // Skipping ahead in a list that hasn't started yet just changes where it starts.
          if (pending) { if (String(pending.ids[index]) === id) start(pending.ids, index); return; }
          const q = store.getState().playQueue.elements, e = q[index] && String(q[index].mediaItemId) === id ? q[index] : q.find(e => String(e.mediaItemId) === id);
          if (e) ready(e.mediaItemId, () => {
            const at = store.getState().playQueue.elements.findIndex(x => x.uid === e.uid);
            if (at >= 0) { d('playQueue/MOVE_TO', at); if (store.getState().playbackControls.playbackState !== 'PLAYING') d('playbackControls/PLAY'); }
          });
        },
        enqueue: ({ ids, position, index }) => {
          if (position === 'now') { started = null; late = []; return start(ids, index); }
          ids.slice(0, 4).forEach(load);
          d(position === 'next' ? 'playQueue/ADD_NEXT' : 'playQueue/ADD_LAST', { context: { id: null, type: 'UNKNOWN' }, mediaItemIds: ids.map(Number) });
        },
        // The rest of a list that was still loading when it started. Dropped if something else has replaced it.
        append: ids => { started ? append(ids) : late.push(...ids); },
        like: () => { const p = store.getState().playbackControls.mediaProduct; if (p) d('content/TOGGLE_FAVORITE_ITEMS', { from: 'heart', items: [{ itemId: Number(p.productId), itemType: 'track' }], moduleId: undefined }); },
      };
      window.__wave = { stop: () => { stopped = true; if (unsubscribe) unsubscribe(); }, run: (n, a) => { if (store && cmd[n]) { cmd[n](a); emit(false); } } };
      const boot = () => {
        if (stopped) return;
        store = find();
        if (!store) return setTimeout(boot, 300);
        // Not a timer: Tidal's window is hidden, and hidden pages run timers up to a second late.
        let queued = false; const tick = new MessageChannel(); tick.port1.onmessage = () => { queued = false; if (!stopped) emit(false); };
        unsubscribe = store.subscribe(() => { if (!queued) { queued = true; tick.port2.postMessage(0); } });
        emit(true);
      };
      boot();
    })()
    """#
}

extension Bridge {
    /// Tidal's progress bar redraws at the display's full speed even when its window is hidden or covered, using half a core.
    /// This takes the bar off the page while Tidal isn't in front. It comes back when Tidal is, even if Wave has quit.
    static func rest(_ hidden: Bool) -> String {
        """
        (() => {
          if (!window.__waveWake) { window.__waveWake = true; window.addEventListener('focus', () => { document.adoptedStyleSheets = document.adoptedStyleSheets.filter(s => s !== window.__waveRest); }); }
          const all = document.adoptedStyleSheets.filter(s => s !== window.__waveRest);
          if (\(hidden)) {
            const s = window.__waveRest = window.__waveRest || new CSSStyleSheet();
            s.replaceSync('[class*="_fillingBlock"], [class*="_knob"] { display: none !important }'); all.push(s);
          }
          document.adoptedStyleSheets = all;
        })()
        """
    }
}

/// Messages from the bridge, folded into a snapshot.
struct BridgeDecoder {
    struct Message: Decodable {
        struct Item: Decodable { var uid: String; var track: RawTrack }
        struct RawTrack: Decodable {
            var id: String, title: String, artist: String, duration: Double
            var artistID: String?, album: String?, albumID: String?, cover: String?, explicit: Bool?
        }
        var type: String, id: String?
        var items: [Item]?
        var signedIn: Bool?, state: String?, index: Int?, time: Double?, syncedAt: Double?, duration: Double?, volume: Double?, muted: Bool?
        var shuffled: Bool?, `repeat`: Int?, tier: String?, codec: String?, bitDepth: Int?, sampleRate: Int?, preview: Bool?, liked: Bool?
    }
    static func coverURL(_ id: String, size: Int = 640) -> URL? {
        URL(string: "https://resources.tidal.com/images/\(id.replacingOccurrences(of: "-", with: "/"))/\(size)x\(size).jpg")
    }
    /// Returns whether Tidal is signed in, when the message says.
    static func apply(_ json: Data, to s: inout PlayerSnapshot, known: [String: Track] = [:]) throws -> Bool? {
        let m = try JSONDecoder().decode(Message.self, from: json)
        if let items = m.items {
            s.queue = items.map { i in
                let t = i.track
                // Tidal knows nothing about songs it hasn't loaded, but Wave does.
                if t.title.isEmpty, let have = known[t.id] { return QueueItem(id: i.uid, track: have) }
                return QueueItem(id: i.uid, track: Track(id: t.id, title: t.title, artist: t.artist, artistID: t.artistID, album: t.album ?? "", albumID: t.albumID,
                    duration: t.duration, artwork: t.cover.flatMap { coverURL($0) }.map(Artwork.remote) ?? .none, isExplicit: t.explicit ?? false))
            }
        }
        guard m.type == "player" else { return nil }
        s.currentIndex = m.index ?? 0
        s.isPlaying = m.state == "PLAYING"
        s.position = m.time ?? 0
        s.positionDate = Date(timeIntervalSince1970: (m.syncedAt ?? 0) / 1000)
        s.duration = (m.duration ?? 0) > 0 ? m.duration! : s.current?.duration ?? 0
        s.volume = (m.volume ?? 100) / 100
        s.isMuted = m.muted ?? false
        s.isShuffled = m.shuffled ?? false
        s.repeatMode = RepeatMode(rawValue: m.repeat ?? 0) ?? .off
        s.format = StreamFormat(tier: m.tier, codec: m.codec, bitDepth: m.bitDepth, sampleRate: m.sampleRate)
        s.isLiked = m.liked ?? false
        return m.signedIn
    }
}
