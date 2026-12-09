-- The browser window's web page, served by streetView.lua at http://127.0.0.1:47170/window (and /window/<tab>).
-- One window for every page the mod shows in the player's browser: Street View, Radio, Base map, Stickman GPS and Track maker,
-- with a tab for each down the left, styled like the HUD's big centre board. Each page is the same page as on its
-- own address, shown in a frame: it loads the first time its tab is opened and then stays loaded, so the radio
-- keeps playing and the maps keep their place while the player looks at another tab. A hidden page stops asking
-- the game for news (window.wwtPaused) until its tab is shown again (window.wwtResume), except the radio.
-- The page asks /windowstate every 2 seconds, from a worker so a browser tab in the background still asks: the
-- game knows the window is open, and a HUD button switches it to that tab (show and n) instead of opening another.
local M = {}

-- The tabs: id (in the address, /window/<id>), name, and the page shown in it.
M.TABS = {
  { id = 'street-view', name = 'Street View', page = '/' },
  { id = 'radio', name = 'Radio', page = '/radio' },
  { id = 'base-map', name = 'Base map', page = '/bases' },
  { id = 'stickman_gps', name = 'Stickman GPS', page = '/navigation/' },
  { id = 'track-maker', name = 'Track maker', page = '/track-maker' },
}

function M.tab(id)
  for _, t in ipairs(M.TABS) do if t.id == id then return t end end
  return nil
end

M.html = [==[<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Worldwide Trucking</title>
<style>
  :root { --bg: #0c1318; --board: #0b1114; --panel: #13201f; --line: #568d7a; --rule: #22302f; --text: #f2f6f5; --dim: #c9d6d2;
    --mute: #7d8b88; --mint: #a7e5c9; --gold: #f2c94c; --red: #eb5757; }
  * { box-sizing: border-box; }
  html, body { margin: 0; height: 100%; color: var(--text); font: 14px/1.4 system-ui, -apple-system, "Segoe UI", sans-serif; }
  body { background: radial-gradient(ellipse at top, #26332f, #111a1c 70%) fixed, #111a1c; padding: 12px; }
  .board { height: 100%; display: grid; grid-template-columns: 210px minmax(0, 1fr); border: 3px solid var(--line); border-radius: 14px;
    background: var(--board); overflow: hidden; box-shadow: 0 16px 48px rgba(0,0,0,.5); }
  nav { display: flex; flex-direction: column; border-right: 1px solid var(--rule); padding: 18px 0 0; min-height: 0; }
  .brand { padding: 0 20px 18px; }
  .brand .small { font-size: 11px; font-weight: bold; letter-spacing: .3em; color: var(--mint); }
  .brand .big { font-size: 19px; font-weight: bold; margin-top: 4px; }
  .brand .big { overflow-wrap: anywhere; }
  .brand .country { font-size: 13px; color: var(--dim); margin-top: 2px; }
  .tabs { display: flex; flex-direction: column; }
  .tab { display: flex; align-items: center; gap: 8px; width: 100%; padding: 12px 20px; font: inherit; font-size: 16px; font-weight: bold; text-align: left;
    color: var(--dim); background: transparent; border: 0; border-left: 4px solid transparent; cursor: pointer; }
  .tab:hover { background: #142220; color: var(--text); }
  .tab.on { background: #1b2a28; color: var(--text); border-left-color: var(--mint); }
  .tab .note { margin-left: auto; font-size: 11px; color: var(--gold); white-space: nowrap; }
  .eq { display: inline-flex; gap: 2px; align-items: flex-end; height: 11px; margin-right: 4px; vertical-align: -1px; }
  .eq i { width: 3px; background: var(--gold); animation: eq 0.9s ease-in-out infinite alternate; }
  .eq i:nth-child(2) { animation-delay: .3s; } .eq i:nth-child(3) { animation-delay: .6s; }
  @keyframes eq { from { height: 3px; } to { height: 11px; } }
  .grow { flex: 1; }
  .foot { padding: 12px 20px 14px; border-top: 1px solid var(--rule); font-size: 12px; color: var(--mute); }
  .foot .live { display: flex; align-items: center; gap: 6px; font-weight: bold; color: var(--dim); }
  .dot { width: 9px; height: 9px; border-radius: 50%; background: var(--mute); flex: none; }
  .dot.live { background: #6fcf97; } .dot.down { background: var(--red); }
  .foot p { margin: 6px 0 0; }
  .foot a { color: var(--mint); }
  main { position: relative; min-width: 0; min-height: 0; }
  main iframe { position: absolute; inset: 0; width: 100%; height: 100%; border: 0; background: var(--bg); }
  /* A tab not shown keeps its size (hidden, not removed), so its map is drawn right when it comes back. */
  main iframe.away { visibility: hidden; pointer-events: none; }
  #switched { position: absolute; left: 50%; bottom: 40px; transform: translateX(-50%); z-index: 5; padding: 6px 14px; border-radius: 8px;
    background: rgba(11,17,20,.92); border: 1px solid var(--gold); color: var(--gold); font-weight: bold; pointer-events: none; }
  [hidden] { display: none !important; }
  @media (max-width: 720px) {
    body { padding: 0; }
    .board { grid-template-columns: minmax(0, 1fr); grid-template-rows: auto minmax(0, 1fr); border-radius: 0; border-width: 0; }
    nav { border-right: 0; border-bottom: 1px solid var(--rule); padding: 0; }
    .brand, .grow, .foot { display: none; }
    .tabs { flex-direction: row; overflow-x: auto; }
    .tab { width: auto; white-space: nowrap; padding: 10px 14px; font-size: 14px; border-left: 0; border-bottom: 3px solid transparent; }
    .tab.on { border-bottom-color: var(--mint); }
  }
</style>
</head>
<body>
<div class="board">
  <nav aria-label="Pages">
    <div class="brand"><div class="small">WORLDWIDE TRUCKING</div><div class="big" id="place">Waiting for your truck</div><div class="country" id="country"></div></div>
    <div class="tabs" id="tabs" role="tablist"></div>
    <div class="grow"></div>
    <div class="foot">
      <div class="live"><span class="dot" id="dot"></span><span id="status">Connecting to the game</span></div>
      <p>Keep this window open. The buttons on the HUD switch its tabs.</p>
      <p><a id="alone" href="/" target="_blank" rel="noopener">Open this page on its own</a></p>
    </div>
  </nav>
  <main id="main"><div id="switched" hidden></div></main>
</div>
<script>
(function () {
  'use strict'
  var TABS = [
    { id: 'street-view', name: 'Street View', page: '/' },
    { id: 'radio', name: 'Radio', page: '/radio', keepGoing: true },
    { id: 'base-map', name: 'Base map', page: '/bases' },
    { id: 'stickman_gps', name: 'Stickman GPS', page: '/navigation/' },
    { id: 'track-maker', name: 'Track maker', page: '/track-maker' }
  ]
  var EVERY = 2000
  var $ = function (id) { return document.getElementById(id) }
  var st = { current: null, n: null, lastOk: 0, tracks: false, radio: null }

  function find (id) { for (var i = 0; i < TABS.length; i++) if (TABS[i].id === id) return TABS[i]; return null }
  function fromAddress () {
    var id = location.pathname.split('/')[2] || new URLSearchParams(location.search).get('tab')
    return find(id) || TABS[0]
  }

  // The page in a tab, when it has loaded: its frame's window (the same web site, so this page can reach it).
  function inner (t) { try { return t.frame && t.frame.contentWindow } catch (e) { return null } }
  function pause (t, paused) {
    if (t.keepGoing) return
    var w = inner(t)
    if (!w) return
    try {
      w.wwtPaused = paused
      if (paused && typeof w.wwtSuspend === 'function') w.wwtSuspend()
      if (!paused && typeof w.wwtResume === 'function') w.wwtResume()
    } catch (e) {}
  }

  TABS.forEach(function (t) {
    var b = document.createElement('button')
    b.type = 'button'; b.className = 'tab'; b.setAttribute('role', 'tab')
    var name = document.createElement('span'); name.textContent = t.name
    var note = document.createElement('span'); note.className = 'note'
    b.appendChild(name); b.appendChild(note)
    b.onclick = function () { show(t) }
    t.button = b; t.note = note
    $('tabs').appendChild(b)
  })

  function show (t, fromGame) {
    if (!t.frame) {
      var f = document.createElement('iframe')
      f.title = t.name
      f.src = t.page + (t.page.indexOf('?') < 0 ? '?' : '&') + 'in=window'
      f.setAttribute('allow', 'autoplay; fullscreen; picture-in-picture')
      f.setAttribute('allowfullscreen', '')
      f.addEventListener('load', function () { pause(t, st.current !== t) })
      t.frame = f
      $('main').appendChild(f)
    }
    TABS.forEach(function (o) {
      var on = o === t
      o.button.className = 'tab' + (on ? ' on' : '')
      o.button.setAttribute('aria-selected', on ? 'true' : 'false')
      if (o.frame) o.frame.className = on ? '' : 'away'
      if (o !== t && o === st.current) pause(o, true)
    })
    var was = st.current
    st.current = t
    if (was !== t) pause(t, false)
    $('alone').href = t.page
    $('alone').textContent = t.id === 'stickman_gps' ? 'Open expanded map' : 'Open this page on its own'
    document.title = t.name + ' · Worldwide Trucking'
    var path = '/window/' + t.id
    if (location.pathname + location.search !== path) { try { history.replaceState(null, '', path) } catch (e) {} }
    if (fromGame) {
      $('switched').textContent = 'The game switched this window to ' + t.name
      $('switched').hidden = false
      clearTimeout(st.flash)
      st.flash = setTimeout(function () { $('switched').hidden = true }, 4000)
    }
    tabsShown()
  }

  // The Track maker tab is only there online (where tracks are made), or while it is the tab shown.
  function tabsShown () {
    var tm = find('track-maker')
    tm.button.hidden = !st.tracks && st.current !== tm
    var radio = find('radio')
    radio.note.textContent = ''
    if (st.radio) {
      var eq = document.createElement('span'); eq.className = 'eq'
      for (var i = 0; i < 3; i++) eq.appendChild(document.createElement('i'))
      radio.note.appendChild(eq); radio.note.appendChild(document.createTextNode('playing'))
      radio.note.title = st.radio
    }
  }

  function status (cls, text) { $('dot').className = 'dot ' + cls; $('status').textContent = text }

  var busy = false
  function ask () {
    if (busy) return
    busy = true
    fetch('/windowstate', { cache: 'no-store' }).then(function (r) { return r.json() }).then(function (d) {
      busy = false
      st.lastOk = Date.now()
      status('live', 'Connected to the game')
      if (!d || !d.ok) return
      st.tracks = d.tracks === true
      st.radio = d.radio || null
      $('place').textContent = d.place || 'Waiting for your truck'
      $('country').textContent = d.country || ''
      var n = typeof d.n === 'number' ? d.n : 0
      // The first answer only says where the game's count is; a later, higher count is a HUD button pressed.
      if (st.n !== null && n > st.n && d.show) { var t = find(d.show); if (t) show(t, true) }
      st.n = n
      tabsShown()
    }).catch(function () {
      busy = false
      st.n = null
      status('down', 'Can’t reach the game. Is BeamNG running?')
    })
  }

  show(fromAddress())
  ask()
  // A worker keeps time: browsers slow a background tab's own timers down to once a minute, but not a worker's.
  var ticking = false
  try {
    var code = 'setInterval(function () { postMessage(1) }, ' + EVERY + ')'
    var worker = new Worker(URL.createObjectURL(new Blob([code], { type: 'text/javascript' })))
    worker.onmessage = ask
    ticking = true
  } catch (e) {}
  if (!ticking) setInterval(ask, EVERY)
})()
</script>
</body>
</html>
]==]

return M
