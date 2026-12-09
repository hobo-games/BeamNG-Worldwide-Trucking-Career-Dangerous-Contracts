-- The Track maker's web page, served by streetView.lua at http://127.0.0.1:47170/track-maker. The track being made in
-- Time Trials (Make a track) on a map (OpenStreetMap or satellite pictures, through Leaflet). Its gates can be
-- dragged, added on the route line, turned, widened or deleted, the laps and name changed, and Undo pressed. Each
-- change goes to the game (/trackmaker/edit, with the page's key, __KEY__, which the server fills in), which checks
-- it and snaps the gate to the road when it has that road. The page asks the game for the track (/trackmaker) every
-- second. Names and messages are only ever put on the page as text, never as HTML.
local M = {}

M.html = [==[<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Worldwide Trucking Track maker</title>
<link rel="stylesheet" href="https://unpkg.com/leaflet@1.9.4/dist/leaflet.css" crossorigin="">
<style>
  :root { --bg: #0c1318; --panel: #13201f; --line: #568d7a; --rule: #2b3b3f; --text: #f2f6f5; --dim: #c9d6d2; --mute: #7d8b88;
    --mint: #a7e5c9; --gold: #f2c94c; --red: #eb5757; --green: #27ae60; --start: #e0322b; }
  * { box-sizing: border-box; }
  html, body { margin: 0; height: 100%; background: var(--bg); color: var(--text); font: 14px/1.4 system-ui, -apple-system, "Segoe UI", sans-serif; }
  body { display: flex; flex-direction: column; }
  header { display: flex; flex-wrap: wrap; align-items: center; gap: 8px 12px; padding: 8px 14px; background: var(--panel); border-bottom: 1px solid var(--line); }
  h1 { font-size: 19px; margin: 0; }
  .grow { flex: 1; }
  button { font: inherit; font-size: 13px; color: var(--text); background: transparent; border: 1px solid var(--line); border-radius: 4px; padding: 5px 10px; cursor: pointer; }
  button:hover:not(:disabled) { border-color: var(--mint); }
  button:disabled { opacity: .45; cursor: default; }
  button.on { background: var(--mint); color: var(--bg); border-color: var(--mint); font-weight: bold; }
  button.warn { color: #ff8a80; border-color: #8a4b47; }
  input[type=text] { font: inherit; color: var(--text); background: var(--bg); border: 1px solid var(--line); border-radius: 4px; padding: 5px 8px; width: 15em; max-width: 100%; }
  .live { display: flex; align-items: center; gap: 6px; color: var(--dim); font-size: 13px; }
  .dot { width: 9px; height: 9px; border-radius: 50%; background: #7d8b88; flex: none; }
  .dot.live { background: #6fcf97; } .dot.down { background: var(--red); }
  main { flex: 1; display: grid; grid-template-columns: minmax(0, 1fr) 330px; min-height: 0; }
  #map { min-height: 300px; }
  aside { background: var(--panel); border-left: 1px solid var(--line); overflow: auto; }
  .sec { padding: 10px 14px; border-bottom: 1px solid var(--rule); }
  .sec h2 { font-size: 15px; margin: 0 0 6px; }
  .row { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
  .nums { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 6px; margin-bottom: 8px; }
  .nums b { display: block; font-size: 22px; font-variant-numeric: tabular-nums; }
  .nums span { font-size: 12px; color: var(--dim); }
  .msg { font-size: 13px; color: var(--gold); min-height: 1.4em; overflow-wrap: anywhere; }
  .state { font-size: 13px; color: var(--dim); margin-top: 4px; overflow-wrap: anywhere; }
  .state.ok { color: #6fcf97; } .state.bad { color: #ff8a80; }
  #elev { width: 100%; height: 80px; display: block; }
  .gate { display: flex; align-items: center; gap: 8px; padding: 5px 6px; border-radius: 4px; cursor: pointer; font-size: 13px; }
  .gate:hover { background: #1a2a29; } .gate.on { background: #3a3420; }
  .gate small { color: var(--mute); margin-left: auto; white-space: nowrap; }
  .num { width: 24px; height: 24px; border-radius: 50%; display: grid; place-items: center; font-weight: bold; font-size: 12px; color: #fff; background: var(--green); flex: none; }
  .num.s { background: var(--start); } .num.f { background: #2d9cdb; }
  .tip { font-size: 12px; color: var(--mute); margin-top: 6px; }
  #closed { position: absolute; inset: 0; display: grid; place-items: center; background: rgba(12, 19, 24, .82); z-index: 1000; padding: 20px; text-align: center; }
  [hidden] { display: none !important; }
  #closed div { max-width: 420px; background: var(--panel); border: 1px solid var(--line); border-radius: 8px; padding: 18px; }
  .mapwrap { position: relative; display: flex; min-height: 0; }
  .mapwrap #map { flex: 1; }
  .leaflet-container { font: inherit; background: #1b2226; }
  .pin { width: 28px; height: 36px; position: relative; }
  .pin span { position: absolute; left: 0; top: 0; width: 28px; height: 28px; border-radius: 50%; display: grid; place-items: center; color: #fff; font-weight: bold; font-size: 13px; border: 2px solid #fff; box-shadow: 0 1px 4px rgba(0,0,0,.5); }
  .pin::after { content: ''; position: absolute; left: 9px; top: 24px; border: 5px solid transparent; border-top: 9px solid #fff; }
  .pin.picked span { border-color: var(--gold); box-shadow: 0 0 0 3px var(--gold); }
  .car { width: 14px; height: 14px; border-radius: 50%; background: #2d9cdb; border: 3px solid #fff; box-shadow: 0 0 0 2px #2d9cdb; }
  @media (max-width: 760px) { main { grid-template-columns: minmax(0, 1fr); grid-template-rows: 60vh auto; } aside { border-left: 0; border-top: 1px solid var(--line); } }
</style>
</head>
<body>
<header>
  <h1>Track maker</h1>
  <input type="text" id="name" maxlength="40" placeholder="Name your track" aria-label="Track name" autocomplete="off">
  <button type="button" id="sprint">Sprint</button>
  <button type="button" id="circuit">Circuit</button>
  <span class="grow"></span>
  <button type="button" id="vMap" class="on" aria-pressed="true">Map</button>
  <button type="button" id="vSat" aria-pressed="false">Satellite</button>
  <button type="button" id="fit" title="Show the whole track">Whole track</button>
  <button type="button" id="findCar" title="Show the race car">Car</button>
  <button type="button" id="undo">Undo</button>
  <div class="live"><span class="dot" id="dot"></span><span id="status">Connecting</span></div>
</header>
<main>
  <div class="mapwrap"><div id="map" role="region" aria-label="Map of the track"></div>
    <div id="closed" hidden><div><h2 style="margin-top:0">No track open</h2><p id="closedWhy"></p><p class="tip">This page shows it as soon as you start one. Keep it open.</p></div></div>
  </div>
  <aside>
    <div class="sec">
      <div class="nums"><div><b id="nGates">0</b><span>gates</span></div><div><b id="nKm">0.0</b><span id="kmLabel">km</span></div><div><b id="nLaps">1</b><span>laps</span></div></div>
      <div class="row" id="lapsRow"><span>Laps</span><button type="button" id="lm" aria-label="One lap fewer">&minus;</button><button type="button" id="lp" aria-label="One lap more">+</button><span class="tip" style="margin:0">The test run is one lap.</span></div>
      <div class="msg" id="msg" role="status"></div>
      <div class="state" id="state"></div>
    </div>
    <div class="sec">
      <h2 id="hTitle">Height</h2>
      <svg id="elev" aria-label="Height along the track"></svg>
    </div>
    <div class="sec" id="pickSec" hidden>
      <h2 id="pickTitle">Gate</h2>
      <div class="row"><span style="min-width:4.5em">Width <b id="pickW"></b></span><button type="button" id="wm" aria-label="Narrower">&minus;</button><button type="button" id="wp" aria-label="Wider">+</button></div>
      <div class="row" style="margin-top:6px"><span style="min-width:4.5em">Turn</span><button type="button" id="tl" title="Turn 10 degrees left">&#8634; 10&deg;</button><button type="button" id="tr" title="Turn 10 degrees right">&#8635; 10&deg;</button><button type="button" id="flip" title="Face the other way">Flip</button></div>
      <div class="row" style="margin-top:8px"><button type="button" id="del" class="warn">Delete gate</button><button type="button" id="unpick">Done</button></div>
      <div class="tip">The arrow on the map shows the way through the gate. Drag the pin to move it.</div>
    </div>
    <div class="sec">
      <div class="row" style="justify-content:space-between"><h2 style="margin:0">Gates</h2><button type="button" id="addEnd" aria-pressed="false">Add at the end</button></div>
      <div id="list" style="margin-top:6px"></div>
      <div class="tip">Drag a pin to move a gate. Click the route line to add a gate there. Test runs and Send to server are in the game.</div>
    </div>
  </aside>
</main>
<script src="https://unpkg.com/leaflet@1.9.4/dist/leaflet.js" crossorigin=""></script>
<script>
(function () {
  'use strict'
  var KEY = '__KEY__', EVERY = 1000
  var $ = function (id) { return document.getElementById(id) }
  var st = { t: null, key: '', fitted: false, dragging: false, busy: false, addEnd: false, lastOk: 0, sat: false }
  var map = L.map('map', { zoomControl: true }).setView([50.44, 5.97], 14)
  var osm = L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', { maxZoom: 19,
    attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors' })
  var sat = L.tileLayer('https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}', { maxZoom: 19,
    attribution: 'Imagery &copy; Esri, Maxar, Earthstar Geographics' })
  osm.addTo(map)
  var routeLayer = L.layerGroup().addTo(map), gateLayer = L.layerGroup().addTo(map), carMarker = null

  function status (kind, text) { $('dot').className = 'dot ' + kind; $('status').textContent = text }
  function say (text) { $('msg').textContent = text || '' }
  function metres (a, b) {
    var r = 6371000, rad = Math.PI / 180, dLat = (b.lat - a.lat) * rad, dLon = (b.lon - a.lon) * rad
    var h = Math.sin(dLat / 2) * Math.sin(dLat / 2) + Math.cos(a.lat * rad) * Math.cos(b.lat * rad) * Math.sin(dLon / 2) * Math.sin(dLon / 2)
    return 2 * r * Math.asin(Math.min(1, Math.sqrt(h)))
  }
  // A point east and north of (lat, lon), in metres.
  function shift (g, east, north) {
    return [g.lat + north / 111320, g.lon + east / (111320 * Math.cos(g.lat * Math.PI / 180))]
  }
  function label (i, n, t) { return i === 0 ? 'S' : (t.type !== 'circuit' && i === n - 1 ? 'F' : String(i + 1)) }
  function gateName (i, n, t) { return i === 0 ? 'Start' : (t.type !== 'circuit' && i === n - 1 ? 'Finish' : 'Gate ' + (i + 1)) }
  function colour (i, n, t) { return i === 0 ? '#e0322b' : (t.type !== 'circuit' && i === n - 1 ? '#2d9cdb' : '#27ae60') }

  function edit (params) {
    if (st.busy) return
    st.busy = true
    var q = 'k=' + encodeURIComponent(KEY)
    for (var k in params) q += '&' + k + '=' + encodeURIComponent(params[k])
    fetch('/trackmaker/edit?' + q, { cache: 'no-store' }).then(function (r) { return r.json() }).then(function (d) {
      if (d && typeof d.feedback === 'string') say(d.feedback)
    }).catch(function () { say('The game did not answer. Is it still running?') }).then(function () {
      st.busy = false; update(true)
    })
  }

  function drawRoute (t) {
    routeLayer.clearLayers()
    var g = t.gates, n = g.length
    if (n < 2) return
    var pts = g.map(function (x) { return [x.lat, x.lon] })
    if (t.type === 'circuit') pts.push(pts[0])
    var casing = L.polyline(pts, { color: '#0c1318', weight: 9, opacity: 0.5, interactive: false })
    var line = L.polyline(pts, { color: '#f2c94c', weight: 5, opacity: 0.95 })
    line.on('click', function (e) {
      L.DomEvent.stop(e)
      // Which section was clicked: the one whose line passes nearest the click.
      var p = map.latLngToLayerPoint(e.latlng), best = 0, bestD = Infinity
      for (var i = 0; i < pts.length - 1; i++) {
        var d = L.LineUtil.pointToSegmentDistance(p, map.latLngToLayerPoint(pts[i]), map.latLngToLayerPoint(pts[i + 1]))
        if (d < bestD) { bestD = d; best = i }
      }
      edit({ a: 'add', i: best + 2, lat: e.latlng.lat.toFixed(7), lon: e.latlng.lng.toFixed(7) })
    })
    line.bindTooltip('Click to add a gate here', { sticky: true })
    routeLayer.addLayer(casing); routeLayer.addLayer(line)
  }

  function drawGates (t) {
    gateLayer.clearLayers()
    var g = t.gates, n = g.length
    g.forEach(function (x, i) {
      var col = colour(i, n, t), picked = t.selected === i + 1
      // The gate itself: a line across the road, as wide as the gate, and an arrow the way through it.
      var h = x.heading * Math.PI / 180, ex = Math.cos(h), ey = -Math.sin(h), w = x.width / 2
      var a = shift(x, ex * w, ey * w), b = shift(x, -ex * w, -ey * w)
      gateLayer.addLayer(L.polyline([a, b], { color: col, weight: picked ? 6 : 4, opacity: 1, interactive: false }))
      var fx = Math.sin(h), fy = Math.cos(h), aw = Math.min(4, w)
      var tip = shift(x, fx * 12, fy * 12), l1 = shift(x, fx * 4 + ex * aw, fy * 4 + ey * aw), l2 = shift(x, fx * 4 - ex * aw, fy * 4 - ey * aw)
      gateLayer.addLayer(L.polygon([tip, l1, l2], { color: col, fillColor: col, fillOpacity: 1, weight: 1, interactive: false }))
      var el = document.createElement('div')
      el.className = 'pin' + (picked ? ' picked' : '')
      var s = document.createElement('span'); s.style.background = col; s.textContent = label(i, n, t); el.appendChild(s)
      var m = L.marker([x.lat, x.lon], { draggable: true, autoPan: true, title: gateName(i, n, t),
        icon: L.divIcon({ html: el, className: '', iconSize: [28, 36], iconAnchor: [14, 36] }) })
      m.on('dragstart', function () { st.dragging = true })
      m.on('dragend', function () {
        st.dragging = false
        var p = m.getLatLng()
        edit({ a: 'move', i: i + 1, lat: p.lat.toFixed(7), lon: p.lng.toFixed(7) })
      })
      m.on('click', function () { edit({ a: 'select', i: picked ? 0 : i + 1 }) })
      gateLayer.addLayer(m)
    })
  }

  function drawElevation (t) {
    var svg = $('elev'), W = svg.clientWidth || 300, H = svg.clientHeight || 80, g = t.gates
    while (svg.firstChild) svg.removeChild(svg.firstChild)
    var pts = [], d = 0
    g.forEach(function (x, i) { if (i) d += metres(g[i - 1], x); pts.push({ d: d, h: typeof x.alt === 'number' ? x.alt : null, i: i }) })
    if (t.type === 'circuit' && g.length > 2) { d += metres(g[g.length - 1], g[0]); pts.push({ d: d, h: g[0].alt, i: 0 }) }
    var hs = pts.filter(function (p) { return p.h !== null }).map(function (p) { return p.h })
    if (pts.length < 2 || hs.length < 2) { $('hTitle').textContent = 'Height'; return }
    var lo = Math.min.apply(null, hs), hi = Math.max.apply(null, hs), span = Math.max(hi - lo, 10), climb = 0
    for (var k = 1; k < pts.length; k++) if (pts[k].h !== null && pts[k - 1].h !== null && pts[k].h > pts[k - 1].h) climb += pts[k].h - pts[k - 1].h
    var X = function (v) { return 4 + v / d * (W - 8) }, Y = function (h) { return H - 16 - (h - lo) / span * (H - 26) }
    var ns = 'http://www.w3.org/2000/svg', line = pts.filter(function (p) { return p.h !== null }).map(function (p) { return X(p.d).toFixed(1) + ',' + Y(p.h).toFixed(1) }).join(' ')
    var area = document.createElementNS(ns, 'polygon')
    area.setAttribute('points', '4,' + (H - 16) + ' ' + line + ' ' + (W - 4) + ',' + (H - 16)); area.setAttribute('fill', 'rgba(167,229,201,.18)')
    var pl = document.createElementNS(ns, 'polyline')
    pl.setAttribute('points', line); pl.setAttribute('fill', 'none'); pl.setAttribute('stroke', '#a7e5c9'); pl.setAttribute('stroke-width', '2')
    svg.appendChild(area); svg.appendChild(pl)
    pts.forEach(function (p, k) {
      if (k === pts.length - 1 && t.type === 'circuit') return
      var tx = document.createElementNS(ns, 'text')
      tx.setAttribute('x', X(p.d)); tx.setAttribute('y', H - 3); tx.setAttribute('font-size', '10'); tx.setAttribute('text-anchor', 'middle')
      tx.setAttribute('fill', t.selected === p.i + 1 ? '#f2c94c' : '#7d8b88'); tx.textContent = label(p.i, g.length, t)
      svg.appendChild(tx)
    })
    $('hTitle').textContent = 'Height ' + Math.round(lo) + ' to ' + Math.round(hi) + ' m, climbs ' + Math.round(climb) + ' m' + (t.type === 'circuit' ? ' a lap' : '')
  }

  function drawSide (t) {
    var g = t.gates, n = g.length, laps = t.type === 'circuit' ? (t.laps || 1) : 1
    $('nGates').textContent = n
    $('nKm').textContent = typeof t.km === 'number' ? t.km.toFixed(1) : '-'
    $('kmLabel').textContent = t.type === 'circuit' ? 'km a lap' : 'km'
    $('nLaps').textContent = laps
    $('lapsRow').hidden = t.type !== 'circuit'
    $('lm').disabled = laps <= 1; $('lp').disabled = laps >= (t.maxLaps || 10)
    $('sprint').className = t.type === 'sprint' ? 'on' : ''; $('circuit').className = t.type === 'circuit' ? 'on' : ''
    $('undo').disabled = !t.canUndo
    if (document.activeElement !== $('name')) $('name').value = t.name || ''
    var s = $('state')
    if (t.testing) { s.className = 'state'; s.textContent = 'A test run is going in the game. Changes wait until it ends.' }
    else if (t.problem) { s.className = 'state bad'; s.textContent = t.problem }
    else if (t.tested) { s.className = 'state ok'; s.textContent = 'Tested as it is. Send it to the server from the game.' }
    else { s.className = 'state'; s.textContent = 'Ready for a test run in the game.' }
    if (!t.inCar && !t.testing) { s.className = 'state bad'; s.textContent = 'Get in the race car in the game to change the track.' }
    if (st.lastFeedback !== t.feedback) { st.lastFeedback = t.feedback; say(t.feedback) }
    var list = $('list'); while (list.firstChild) list.removeChild(list.firstChild)
    var d = 0
    g.forEach(function (x, i) {
      if (i) d += metres(g[i - 1], x)
      var row = document.createElement('div'); row.className = 'gate' + (t.selected === i + 1 ? ' on' : '')
      var num = document.createElement('span'); num.className = 'num' + (i === 0 ? ' s' : (t.type !== 'circuit' && i === n - 1 ? ' f' : ''))
      num.textContent = label(i, n, t)
      var nm = document.createElement('span'); nm.textContent = gateName(i, n, t) + (x.snapped ? '' : ', not on a road')
      var sm = document.createElement('small'); sm.textContent = (d / 1000).toFixed(2) + ' km · ' + x.width + ' m'
      row.appendChild(num); row.appendChild(nm); row.appendChild(sm)
      row.addEventListener('click', function () { map.panTo([x.lat, x.lon]); edit({ a: 'select', i: t.selected === i + 1 ? 0 : i + 1 }) })
      list.appendChild(row)
    })
    var p = t.selected && g[t.selected - 1]
    $('pickSec').hidden = !p
    if (p) {
      $('pickTitle').textContent = gateName(t.selected - 1, n, t); $('pickW').textContent = p.width + ' m'
      $('wm').disabled = p.width <= t.minWidth; $('wp').disabled = p.width >= t.maxWidth
      $('del').disabled = n <= 1
    }
    $('addEnd').disabled = n >= t.maxGates
  }

  function render (t) {
    st.t = t
    $('closed').hidden = !!t.open
    if (!t.open) { $('closedWhy').textContent = t.problem || ''; routeLayer.clearLayers(); gateLayer.clearLayers() }
    if (t.car) {
      if (!carMarker) {
        var el = document.createElement('div'); el.className = 'car'
        carMarker = L.marker([t.car.lat, t.car.lon], { interactive: false, keyboard: false, zIndexOffset: -100,
          icon: L.divIcon({ html: el, className: '', iconSize: [14, 14], iconAnchor: [7, 7] }) }).addTo(map)
      } else carMarker.setLatLng([t.car.lat, t.car.lon])
    }
    if (!t.open) return
    var key = JSON.stringify([t.gates, t.type, t.selected])
    if (key !== st.key) { st.key = key; drawRoute(t); drawGates(t); drawElevation(t) }
    drawSide(t)
    if (!st.fitted && t.gates.length) { fit(); st.fitted = true }
    else if (!st.fitted && t.car) map.setView([t.car.lat, t.car.lon], 16)
  }

  function fit () {
    var t = st.t
    if (!t || !t.gates || !t.gates.length) return
    if (t.gates.length === 1) { map.setView([t.gates[0].lat, t.gates[0].lon], 17); return }
    map.fitBounds(L.latLngBounds(t.gates.map(function (x) { return [x.lat, x.lon] })), { padding: [40, 40] })
  }

  // In the browser window, a tab not shown is paused (window.wwtPaused) and catches up when shown again.
  function update (force) {
    if ((st.dragging || st.busy || window.wwtPaused) && !force) return
    fetch('/trackmaker', { cache: 'no-store' }).then(function (r) { return r.json() }).then(function (t) {
      st.lastOk = Date.now(); status('live', 'Live')
      if (t && t.ok && !st.dragging) render(t)
    }).catch(function () {
      if (Date.now() - st.lastOk > 4000) status('down', 'The game is not answering')
    })
  }

  map.on('click', function (e) {
    var t = st.t
    if (!st.addEnd || !t || !t.open) return
    edit({ a: 'add', i: t.gates.length + 1, lat: e.latlng.lat.toFixed(7), lon: e.latlng.lng.toFixed(7) })
  })
  $('addEnd').addEventListener('click', function () {
    st.addEnd = !st.addEnd
    this.className = st.addEnd ? 'on' : ''; this.setAttribute('aria-pressed', st.addEnd)
    map.getContainer().style.cursor = st.addEnd ? 'crosshair' : ''
    say(st.addEnd ? 'Click the map to add gates after the last one. Press Add at the end again to stop.' : '')
  })
  function setView (s) {
    st.sat = s
    if (s) { map.removeLayer(osm); sat.addTo(map) } else { map.removeLayer(sat); osm.addTo(map) }
    $('vMap').className = s ? '' : 'on'; $('vSat').className = s ? 'on' : ''
    $('vMap').setAttribute('aria-pressed', !s); $('vSat').setAttribute('aria-pressed', s)
  }
  $('vMap').addEventListener('click', function () { setView(false) })
  $('vSat').addEventListener('click', function () { setView(true) })
  $('fit').addEventListener('click', fit)
  $('findCar').addEventListener('click', function () { if (st.t && st.t.car) map.setView([st.t.car.lat, st.t.car.lon], Math.max(map.getZoom(), 16)) })
  $('undo').addEventListener('click', function () { edit({ a: 'undo' }) })
  $('sprint').addEventListener('click', function () { edit({ a: 'type', kind: 'sprint' }) })
  $('circuit').addEventListener('click', function () { edit({ a: 'type', kind: 'circuit' }) })
  $('lm').addEventListener('click', function () { if (st.t) edit({ a: 'laps', n: (st.t.laps || 1) - 1 }) })
  $('lp').addEventListener('click', function () { if (st.t) edit({ a: 'laps', n: (st.t.laps || 1) + 1 }) })
  $('name').addEventListener('change', function () { edit({ a: 'name', name: this.value }) })
  $('name').addEventListener('keydown', function (e) { if (e.key === 'Enter') this.blur() })
  function picked () { return st.t && st.t.selected && st.t.gates[st.t.selected - 1] }
  $('wm').addEventListener('click', function () { var p = picked(); if (p) edit({ a: 'width', i: st.t.selected, w: p.width - 2 }) })
  $('wp').addEventListener('click', function () { var p = picked(); if (p) edit({ a: 'width', i: st.t.selected, w: p.width + 2 }) })
  $('tl').addEventListener('click', function () { if (picked()) edit({ a: 'turn', i: st.t.selected, by: -10 }) })
  $('tr').addEventListener('click', function () { if (picked()) edit({ a: 'turn', i: st.t.selected, by: 10 }) })
  $('flip').addEventListener('click', function () { if (picked()) edit({ a: 'turn', i: st.t.selected, by: 180 }) })
  $('del').addEventListener('click', function () { if (picked()) edit({ a: 'delete', i: st.t.selected }) })
  $('unpick').addEventListener('click', function () { edit({ a: 'select', i: 0 }) })

  window.wwtResume = function () { map.invalidateSize(); update(true) }
  update(true)
  setInterval(update, EVERY)
})()
</script>
</body>
</html>
]==]

return M
