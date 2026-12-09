local T = dofile((arg[0]:match('^(.*)[/\\]') or '.') .. '/testlib.lua')
local F = require('fixtures')
local SV = require('earthFreight/streetView')

-- A fake LuaSocket: a listening socket with a queue of connections, each with its request text,
-- that may arrive in pieces, and the bytes the server sent back.
local function fakeSocket()
  local lib = { listening = nil, queue = {}, binds = 0 }
  local function client(request, chunk, sendChunk)
    local c = { request = request, at = 1, out = '', closed = false }
    function c:settimeout() end
    function c:receive(n)
      if self.at > #self.request then return nil, 'timeout', '' end
      local size = math.min(n, chunk or n)
      local piece = self.request:sub(self.at, self.at + size - 1)
      self.at = self.at + #piece
      return nil, 'timeout', piece
    end
    function c:send(data, from)
      local upto = math.min(#data, from - 1 + (sendChunk or #data))
      self.out = self.out .. data:sub(from, upto)
      if upto < #data then return nil, 'timeout', upto end
      return upto
    end
    function c:close() self.closed = true end
    return c
  end
  lib.client = client
  function lib.tcp()
    local s = { closed = false }
    function s:bind(host, port)
      lib.binds = lib.binds + 1
      if lib.busy then return nil, 'address already in use' end
      s.host, s.port = host, port; return 1
    end
    function s:listen() lib.listening = s; return 1 end
    function s:settimeout() end
    function s:accept()
      local c = table.remove(lib.queue, 1)
      if c then return c end
      return nil, 'timeout'
    end
    function s:close() s.closed = true; if lib.listening == s then lib.listening = nil end end
    return s
  end
  return lib
end
local function get(path, host) return 'GET ' .. path .. ' HTTP/1.1\r\nHost: ' .. (host or '127.0.0.1:47170') .. '\r\nAccept: */*\r\n\r\n' end
local function body(c) return c.out:match('\r\n\r\n(.*)$') end

-- Starting binds this computer only.
do
  local lib = fakeSocket()
  local s = SV.new({ socket = lib })
  T.check(not s.on, 'off until started')
  T.check(s:start(), 'starts'); T.check(s.on, 'on once started')
  T.eq(lib.listening.host, '127.0.0.1', 'listens on this computer only'); T.eq(lib.listening.port, 47170, 'on its port')
  T.check(s:start(), 'starting again is fine'); T.eq(lib.binds, 1, 'and does not bind twice')
  T.eq(s:url(), 'http://127.0.0.1:47170/', 'its address')

  -- The page and the position.
  local page = lib.client(get('/'))
  local pos = lib.client(get('/position?t=1'), 7) -- the request arrives seven bytes at a time
  lib.queue = { page, pos }
  local asked = 0
  local function position() asked = asked + 1; return { ok = true, latitude = -33.75, longitude = 150.7, heading = 90.5, street = 'Great "Western" Hwy' } end
  for i = 1, 40 do s:poll(i * 0.01, position) end
  T.check(page.out:find('^HTTP/1.1 200 OK') ~= nil, 'page served')
  T.check(page.out:find('Content-Type: text/html', 1, true) ~= nil, 'as HTML')
  T.check(body(page):find('Worldwide Trucking Street View', 1, true) ~= nil, 'the Street View page')
  T.check(page.closed, 'connection closed after the page')
  T.check(pos.out:find('application/json', 1, true) ~= nil, 'position is JSON')
  T.eq(body(pos), '{"heading":90.5,"latitude":-33.75,"longitude":150.7,"ok":true,"street":"Great \\"Western\\" Hwy"}', 'position body')
  T.eq(asked, 1, 'position built once, only when asked')
  T.eq(#s.clients, 0, 'no connections left over')

  -- A reply bigger than one send goes out in pieces.
  local slow = lib.client(get('/'), nil, 100)
  lib.queue = { slow }
  for i = 1, 400 do s:poll(1 + i * 0.001, position) end
  T.eq(#body(slow), #require('earthFreight/streetViewPage').html, 'whole page sent in pieces')

  -- Web sites using another name for this computer are refused.
  local evil = lib.client(get('/position', 'evil.example:47170'))
  local local2 = lib.client(get('/position', 'localhost:47170'))
  local nohost = lib.client('GET /position HTTP/1.1\r\n\r\n')
  local post = lib.client('POST /position HTTP/1.1\r\nHost: 127.0.0.1:47170\r\n\r\n')
  local missing = lib.client(get('/secret'))
  lib.queue = { evil, local2, nohost, post, missing }
  for i = 1, 10 do s:poll(2 + i * 0.01, position) end
  T.check(evil.out:find('^HTTP/1.1 403') ~= nil, 'other host names refused')
  T.check(not evil.out:find('latitude', 1, true), 'and told nothing')
  T.check(local2.out:find('^HTTP/1.1 200') ~= nil, 'localhost works too')
  T.check(nohost.out:find('^HTTP/1.1 403') ~= nil, 'no Host refused')
  T.check(post.out:find('^HTTP/1.1 405') ~= nil, 'only GET')
  T.check(missing.out:find('^HTTP/1.1 404') ~= nil, 'unknown path is not found')

  -- A browser that never finishes its request is let go.
  local stuck = lib.client('GET / HTTP/1.1\r\nHost: 127')
  lib.queue = { stuck }
  s:poll(3, position); s:poll(3.1, position)
  T.eq(#s.clients, 1, 'waits for the rest of the request')
  s:poll(3 + SV.CLIENT_SECONDS + 1, position)
  T.eq(#s.clients, 0, 'then gives up'); T.check(stuck.closed, 'and closes it')

  -- A failing position never breaks the server.
  local broken = lib.client(get('/position'))
  lib.queue = { broken }
  for i = 1, 5 do s:poll(20 + i * 0.01, function() error('boom') end) end
  T.eq(body(broken), '{"ok":false,"reason":"internal_error"}', 'a failing position reports an error')

  s:stop()
  T.check(not s.on, 'off once stopped'); T.check(lib.listening == nil, 'port let go')
  s:poll(30, position) -- polling a stopped server does nothing
end

-- A busy port, or no socket library, is reported, not thrown.
do
  local lib = fakeSocket(); lib.busy = true
  local s = SV.new({ socket = lib })
  local ok, why = s:start()
  T.check(not ok, 'busy port fails'); T.eq(why, 'port_busy', 'and says why'); T.check(not s.on, 'stays off')
  local none = SV.new({ socket = {} })
  ok, why = none:start(); T.eq(why, 'no_socket', 'no socket library')
end

-- JSON
T.eq(SV.encode({ a = 0 / 0, b = 1e300 * 1e10, c = 'line\nbreak\1' }), '{"a":null,"b":null,"c":"line\\nbreak\\u0001"}', 'JSON escapes')
T.eq(SV.encode(-33.12345678), '-33.1234568', 'seven decimals')
T.eq(SV.encode({ { a = 1 }, { a = 2 } }), '[{"a":1},{"a":2}]', 'a list is a JSON array')
T.eq(SV.encode({ list = { 3 }, none = {} }), '{"list":[3],"none":{}}', 'in an object too, and an empty table is {}')

-- In the game: the Street View button.
do
  local lib = fakeSocket()
  local opened = {}
  local c, io, a = F.controller({ streetView = SV.new({ socket = lib }), openUrl = function(url) opened[#opened + 1] = url; return true end })
  a.pose = F.position(-33.75, 150.7)
  a.names = { street = 'High Street', place = 'Penrith', region = 'New South Wales', country = 'Australia' }
  c:tick(0.1)
  T.check(c:view().streetView ~= nil, 'HUD offers Street View'); T.check(not c:view().streetView.on, 'off at first')
  T.check(c:openStreetView(), 'Street View opens')
  T.eq(opened[1], 'http://127.0.0.1:47170/window/street-view', 'the browser window opened at Street View')
  T.eq(c:view().streetView.url, 'http://127.0.0.1:47170/window/street-view', 'HUD has the address for its Copy button')
  T.check(c:view().streetView.feedback:find('copy the address below', 1, true) ~= nil, 'HUD points to the Copy button')
  T.check(c:view().streetView.on, 'shown as on')
  T.eq(io.files['/settings/earthFreight/streetview.json'].on, true, 'remembered for next time')
  local p = c:streetViewPosition()
  T.check(p.ok, 'position ready'); T.eq(p.latitude, -33.75, 'latitude'); T.eq(p.street, 'High Street', 'street')
  T.eq(p.place, 'Penrith', 'town'); T.eq(p.country, 'Australia', 'country')
  local req = lib.client(get('/position'))
  lib.queue = { req }
  c:tick(0.1)
  T.check(body(req):find('"latitude":-33.75', 1, true) ~= nil, 'served from the game frame')

  a.valid, a.reason = false, 'vehicle_required'
  c:tick(0.1)
  T.eq(c:streetViewPosition().reason, 'vehicle_required', 'no car: says why')
  T.check(c:stopStreetView(), 'turned off'); T.check(not c:view().streetView.on, 'shown as off')
  T.eq(io.files['/settings/earthFreight/streetview.json'].on, false, 'off remembered')

  -- Next game: on again by itself when it was left on.
  io.files['/settings/earthFreight/streetview.json'] = { on = true }
  local sv2 = SV.new({ socket = fakeSocket() })
  F.controller({ io = io, streetView = sv2 })
  T.check(sv2.on, 'starts by itself when left on')

  -- No browser opener: the address is given instead.
  local c3 = F.controller({ streetView = SV.new({ socket = fakeSocket() }) })
  c3:openStreetView()
  T.check(c3:view().streetView.feedback:find('copy the address below', 1, true) ~= nil, 'address offered when no browser opens')
  local c5 = F.controller({ streetView = SV.new({ socket = fakeSocket() }), openUrl = function() return false end })
  c5:openStreetView()
  T.eq(c5:view().streetView.feedback, 'To see Street View, copy the address below into your web browser.', 'no browser: asked to paste')
  local c6 = F.controller({ streetView = SV.new({ socket = fakeSocket() }), openUrl = function() error('blocked') end })
  T.check(c6:openStreetView(), 'a failing opener does not break the button')
  T.check(c6:view().streetView.feedback:find('copy the address below', 1, true) ~= nil, 'and the address is offered')
  local busy = fakeSocket(); busy.busy = true
  local c4 = F.controller({ streetView = SV.new({ socket = busy }) })
  T.check(not c4:openStreetView(), 'busy port fails')
  T.check(c4:view().streetView.feedback:find('47170', 1, true) ~= nil, 'and says which port')
  T.eq(F.controller():view().streetView, nil, 'no server, no button')

  -- The Base map: the same server, at /bases, with its data at /basemap.
  local libB = fakeSocket()
  local opened2 = {}
  local cb = F.controller({ streetView = SV.new({ socket = libB }), openUrl = function(url) opened2[#opened2 + 1] = url; return true end })
  cb:tick(0.1)
  T.check(cb:view().baseMap ~= nil, 'HUD offers the base map')
  T.check(cb:openBaseMap(), 'base map opens')
  T.eq(opened2[1], 'http://127.0.0.1:47170/window/base-map', 'the browser window opened at the base map')
  T.eq(cb:view().baseMap.url, 'http://127.0.0.1:47170/window/base-map', 'HUD has its address')
  T.check(cb:view().baseMap.feedback:find('copy the address below', 1, true) ~= nil, 'HUD points to the Copy button')
  local pageReq, dataReq = libB.client(get('/bases')), libB.client(get('/basemap'))
  libB.queue = { pageReq, dataReq }
  cb:tick(0.1); cb:tick(0.1)
  T.eq(body(pageReq), require('earthFreight/baseMapPage').html, 'the base map page')
  T.check(body(dataReq):find('"circles":', 1, true) ~= nil and body(dataReq):find('"ok":true', 1, true) ~= nil, 'and its data')
  -- With a base, its circle reaches the page as a list (it came out as an object of nulls, so none was drawn).
  cb:tick(0.6); cb:tick(0.6)
  cb.profile.progression.balance = 400000
  T.check(cb:claimHome(), 'a base for the map')
  local dataReq2 = libB.client(get('/basemap'))
  libB.queue = { dataReq2 }
  cb:tick(0.1); cb:tick(0.1)
  T.check(body(dataReq2):find('"circles":[{', 1, true) ~= nil, 'the circles are a JSON array of circles')
  T.check(body(dataReq2):find('"town":"Penrith"', 1, true) ~= nil, 'with the base in it')
  local busyB = fakeSocket(); busyB.busy = true
  local cb2 = F.controller({ streetView = SV.new({ socket = busyB }) })
  T.check(not cb2:openBaseMap(), 'busy port fails')
  T.check(cb2:view().baseMap.feedback == nil, 'nothing claimed while off')
end

-- The Radio: the same server, at /radio. The page passes what it plays in ?radio=, for the HUD.
do
  local lib = fakeSocket()
  local opened = {}
  local c = F.controller({ streetView = SV.new({ socket = lib }), openUrl = function(url) opened[#opened + 1] = url; return true end })
  c:tick(0.1)
  T.check(c:view().radio ~= nil and not c:view().radio.open, 'HUD offers the radio, not open yet')
  T.check(c:openRadio(), 'radio opens')
  T.eq(opened[1], 'http://127.0.0.1:47170/window/radio', 'the browser window opened at the radio')
  T.eq(c:view().radio.url, 'http://127.0.0.1:47170/window/radio', 'HUD has its address')
  T.check(c:view().radio.feedback:find('opening in your web browser', 1, true) ~= nil, 'and says where it went')
  local pageReq, posReq = lib.client(get('/radio')), lib.client(get('/position?radio=Lithgow%20Community+Radio'))
  lib.queue = { pageReq, posReq }
  c:tick(0.1); c:tick(0.1)
  T.eq(body(pageReq), require('earthFreight/radioPage').html, 'the radio page')
  T.check(body(posReq):find('"ok":', 1, true) ~= nil, 'the position as usual')
  T.eq(c:view().radio.playing, 'Lithgow Community Radio', 'the HUD shows what is playing')
  T.check(c:view().radio.open, 'and that the page is open')
  local stopped = lib.client(get('/position?radio='))
  lib.queue = { stopped }
  c:tick(0.1); c:tick(0.1)
  T.eq(c:view().radio.playing, nil, 'stopped')
  T.check(c:view().radio.open, 'page still open')
  T.eq(c.streetView:radio(c.clock + 30), nil, 'a page gone quiet is closed')
  local plain = lib.client(get('/position'))
  lib.queue = { plain }
  c:tick(0.1); c:tick(0.1)
  T.check(c:view().radio.open, 'Street View asking does not change the radio')
  local busy = fakeSocket(); busy.busy = true
  local c2 = F.controller({ streetView = SV.new({ socket = busy }) })
  T.check(not c2:openRadio(), 'busy port fails')
  T.check(c2:view().radio.feedback == nil, 'nothing claimed while off')
  T.eq(F.controller():view().radio, nil, 'no server, no radio')
  local page = require('earthFreight/radioPage').html
  for _, part in ipairs({ 'radio-browser.info', "fetch('/position?radio='", 'Follow my truck', 'Push the volume knob', 'Tune: next station', 'Preset ', 'textContent',
      "name: 'Psyndora Chill'", 'Add your own station', 'Remove' }) do
    T.check(page:find(part, 1, true) ~= nil, 'radio page has ' .. part)
  end
  T.check(page:find('innerHTML', 1, true) == nil, 'station names never go in as HTML')
end

-- What the radio page says it plays: decoded, plain text, short.
do
  T.eq(SV.radioParam('/position'), nil, 'nothing said')
  T.eq(SV.radioParam('/position?radio='), '', 'stopped')
  T.eq(SV.radioParam('/position?x=1&radio=Triple%20J%2B'), 'Triple J+', 'decoded')
  T.eq(SV.radioParam('/position?radio=%3Cb%3EHi%3C%2Fb%3E%0A'), 'bHi/b', 'no markup or control characters')
  T.eq(#SV.radioParam('/position?radio=' .. string.rep('a', 200)), 60, 'at most 60 characters')
  T.eq(SV.radioParam('/position?radio=' .. string.rep('a', 59) .. '%C3%A9'), string.rep('a', 59), 'never half a letter')
end

-- The Track maker page: served with its key, its track as JSON, and changes only with the key.
do
  local lib = fakeSocket()
  local s = SV.new({ socket = lib, key = 'abc123' })
  s:start()
  T.eq(#SV.newKey(), 24, 'a key is 24 hex digits'); T.check(SV.newKey() ~= SV.newKey(), 'and new every time')
  T.check(SV.new({ socket = lib }).key ~= SV.new({ socket = lib }).key, 'each server has its own')
  local edits = {}
  local maker = {
    view = function() return { ok = true, open = true, gates = { { lat = 1, lon = 2 } } } end,
    edit = function(q) edits[#edits + 1] = q; return { ok = true, feedback = 'Moved.' } end,
  }
  local page, data = lib.client(get('/track-maker')), lib.client(get('/trackmaker'))
  local good = lib.client(get('/trackmaker/edit?k=abc123&a=move&i=2&lat=44.1&lon=7.2'))
  local nokey = lib.client(get('/trackmaker/edit?a=delete&i=1'))
  local wrong = lib.client(get('/trackmaker/edit?k=abc124&a=delete&i=1'))
  local other = lib.client(get('/trackmaker/edit?k=abc123&a=delete&i=1', 'evil.example:47170'))
  lib.queue = { page, data, good, nokey, wrong, other }
  for i = 1, 40 do s:poll(i * 0.01, nil, nil, maker) end
  T.check(body(page):find('Track maker', 1, true) ~= nil, 'the page is served')
  T.check(body(page):find("KEY = 'abc123'", 1, true) ~= nil, 'with its key in it')
  T.check(body(page):find('__KEY__', 1, true) == nil, 'filled in')
  T.eq(body(data), '{"gates":[{"lat":1,"lon":2}],"ok":true,"open":true}', 'the track as JSON')
  T.eq(body(good), '{"feedback":"Moved.","ok":true}', 'a change with the key is made')
  T.eq(#edits, 1, 'only that one')
  T.eq(edits[1].a, 'move', 'what to do'); T.eq(edits[1].lat, '44.1', 'and where')
  T.check(nokey.out:find('^HTTP/1.1 403') ~= nil, 'no key: refused')
  T.check(wrong.out:find('^HTTP/1.1 403') ~= nil, 'the wrong key: refused')
  T.check(other.out:find('^HTTP/1.1 403') ~= nil, 'another site\'s name: refused')
  local none = lib.client(get('/trackmaker'))
  lib.queue = { none }
  for i = 1, 10 do s:poll(1 + i * 0.01) end
  T.eq(body(none), '{"ok":false,"reason":"internal_error"}', 'no track maker: an answer, not a crash')
  local html = require('earthFreight/trackMakerPage').html
  for _, part in ipairs({ 'tile.openstreetmap.org', 'World_Imagery', "'/trackmaker/edit?'", 'draggable: true', 'Add at the end',
      'textContent', 'Whole track', 'Satellite' }) do
    T.check(html:find(part, 1, true) ~= nil, 'track maker page has ' .. part)
  end
  T.check(html:find('innerHTML', 1, true) == nil, 'names never go in as HTML')
  T.eq(SV.query('/x?a=1&b=two%20words&a=3').a, '1', 'the first of each name')
  T.eq(SV.query('/x?a=1&b=two%20words').b, 'two words', 'decoded')
  T.eq(SV.query('/x'), nil, 'no query')
end

-- The game opens the Track maker in the browser, and the tab shows its address.
do
  local lib = fakeSocket()
  local opened = {}
  local c = F.controller({ streetView = SV.new({ socket = lib }), openUrl = function(url) opened[#opened + 1] = url; return true end })
  T.check(c:openTrackMaker(), 'opens')
  T.eq(opened[1], 'http://127.0.0.1:47170/window/track-maker', 'the browser window at the Track maker')
  T.check(require('earthFreight/browser').safe(opened[1]), 'an address the browser opener takes')
  local data = lib.client(get('/trackmaker'))
  lib.queue = { data }
  c:tick(0.1); c:tick(0.1)
  T.check(body(data):find('"open":false', 1, true) ~= nil, 'no track open: the page is told so')
end

-- The browser window: every page in one window, a tab for each.
do
  local lib = fakeSocket()
  local s = SV.new({ socket = lib })
  s:start()
  local hub = require('earthFreight/hubPage')
  local plain, atRadio, bad = lib.client(get('/window')), lib.client(get('/window/radio')), lib.client(get('/window/nope'))
  lib.queue = { plain, atRadio, bad }
  for i = 1, 20 do s:poll(i * 0.01) end
  T.eq(body(plain), hub.html, 'the browser window is served')
  T.eq(body(atRadio), hub.html, 'at a tab too')
  T.check(bad.out:find('^HTTP/1.1 404') ~= nil, 'no such tab: not found')
  for _, t in ipairs(hub.TABS) do
    T.check(hub.html:find("id: '" .. t.id .. "', name: '" .. t.name .. "', page: '" .. t.page .. "'", 1, true) ~= nil, 'the page lists the ' .. t.name .. ' tab')
    T.check(require('earthFreight/browser').safe(s:windowUrl(t.id)), t.name .. ': an address the browser opener takes')
  end
  T.check(hub.html:find('DANGEROUS', 1, true) == nil, 'the top left says where the truck is, not the mod\'s full title')
  for _, part in ipairs({ "fetch('/windowstate'", 'new Worker', 'wwtPaused', 'wwtResume', 'textContent', 'history.replaceState' }) do
    T.check(hub.html:find(part, 1, true) ~= nil, 'browser window page has ' .. part)
  end
  T.check(hub.html:find('innerHTML', 1, true) == nil, 'nothing goes in as HTML')
  T.eq(s:windowUrl('radio'), 'http://127.0.0.1:47170/window/radio', 'a tab\'s address')
  T.eq(s:windowUrl('nope'), 'http://127.0.0.1:47170/window', 'an unknown tab: the window')
  for _, name in ipairs({ 'streetViewPage', 'baseMapPage', 'trackMakerPage' }) do
    local html = require('earthFreight/' .. name).html
    T.check(html:find('window.wwtPaused', 1, true) ~= nil and html:find('window.wwtResume', 1, true) ~= nil, name .. ' pauses while its tab is hidden')
  end
  T.check(require('earthFreight/streetViewPage').html:find('host.documentPictureInPicture', 1, true) ~= nil, 'Street View pops out from the window')

  -- The game sees the window while it asks, and asks it to switch tabs.
  T.check(not s:windowOpen(1), 'not open before it asks')
  local st = lib.client(get('/windowstate'))
  lib.queue = { st }
  for i = 1, 10 do s:poll(1 + i * 0.01, nil, nil, nil, function() return { tracks = true, place = 'Penrith', country = 'Australia' } end) end
  T.eq(body(st), '{"country":"Australia","n":0,"ok":true,"place":"Penrith","tracks":true}', 'its state, with where the truck is')
  T.check(s:windowOpen(5), 'open while it keeps asking')
  T.check(not s:windowOpen(1.1 + SV.WINDOW_SECONDS + 1), 'closed once it stops')
  T.check(not s:show('nope'), 'no such tab')
  T.check(s:show('radio'), 'switch to the radio')
  local st2 = lib.client(get('/windowstate'))
  lib.queue = { st2 }
  for i = 1, 10 do s:poll(2 + i * 0.01) end
  T.eq(body(st2), '{"n":1,"ok":true,"show":"radio","tracks":false}', 'the window is told, once')
end

-- In the game: a HUD button switches the open window instead of opening another.
do
  local lib = fakeSocket()
  local opened = {}
  local c = F.controller({ streetView = SV.new({ socket = lib }), openUrl = function(url) opened[#opened + 1] = url; return true end })
  c:tick(0.1)
  T.check(c:openRadio(), 'radio opens')
  T.eq(#opened, 1, 'the browser window opened')
  local st = lib.client(get('/windowstate'))
  lib.queue = { st }
  c:tick(0.1); c:tick(0.1)
  T.check(body(st):find('"tracks":false', 1, true) ~= nil, 'offline: no Track maker tab')
  T.check(c:openStreetView(), 'Street View')
  T.eq(#opened, 1, 'no second window')
  T.eq(c:view().streetView.feedback, 'Street View is showing in your browser window.', 'the HUD says where it is')
  T.check(c:openBaseMap(), 'the base map'); T.eq(#opened, 1, 'still one window')
  T.eq(c:view().baseMap.feedback, 'The base map is showing in your browser window.', 'and says so')
  local st2 = lib.client(get('/windowstate'))
  lib.queue = { st2 }
  c:tick(0.1); c:tick(0.1)
  T.check(body(st2):find('"n":2', 1, true) ~= nil and body(st2):find('"show":"base-map"', 1, true) ~= nil, 'the window switches to the last pressed')
  for _ = 1, 120 do c:tick(0.1) end
  T.check(c:openRadio(), 'radio again, with the window gone quiet')
  T.eq(#opened, 2, 'a window closed for a while: opened again')
  T.eq(opened[2], 'http://127.0.0.1:47170/window/radio', 'at the radio')
end

do
  local lib = fakeSocket()
  local read = 0
  local opened = {}
  local s = SV.new({ socket = lib, readFile = function(path)
    read = read + 1
    return path == '/ui/stickman/index.html' and '<script type="module" src="./app.js"></script>' or nil
  end })
  local c = F.controller({ streetView = s, openUrl = function(url) opened[#opened + 1] = url; return true end })
  T.check(c:openNavigation(), 'HUD opens STICKMAN')
  T.eq(opened[1], 'http://127.0.0.1:47170/window/stickman_gps', 'opens the hub at STICKMAN')
  T.eq(c:view().navigation.url, opened[1], 'HUD can copy the address')
  local page = lib.client(get('/navigation/?in=window'))
  local popout = lib.client(get('/navigation/'))
  local config = lib.client(get('/navigation/config'))
  local job = lib.client(get('/navigation/job'))
  local bad = lib.client(get('/navigation/../config.example.json'))
  local hub = lib.client(get('/window/stickman_gps'))
  local position = lib.client(get('/position'))
  local state = lib.client(get('/windowstate'))
  lib.queue = { page, popout, config, job, bad, hub, position, state }
  c:tick(0.1)
  T.eq(body(page), '<script type="module" src="/navigation/app.js"></script>', 'navigation iframe uses existing server assets')
  T.eq(body(popout), body(page), 'same page in the pop-out')
  T.eq(read, 1, 'allowlist and resident asset cache avoid repeated file reads')
  T.check(body(config):find('"freeRouting":true', 1, true) ~= nil, 'routing is on in the packaged config')
  T.eq(body(job), '{"ok":true}', 'no active delivery')
  T.check(bad.out:find('^HTTP/1.1 404') ~= nil, 'no file paths outside the allowlist')
  T.eq(body(hub), require('earthFreight/hubPage').html, 'standard window address serves the hub')
  T.check(body(position):find('"latitude":-33.75', 1, true) ~= nil, 'same live GPS as Street View')
  T.check(c:openNavigation(), 'HUD switches the existing hub to STICKMAN')
  T.eq(#opened, 1, 'keeps the existing browser window')
  local switched = lib.client(get('/windowstate'))
  lib.queue = { switched }
  c:tick(0.1)
  T.check(body(switched):find('"show":"stickman_gps"', 1, true) ~= nil, 'HUD switch command reaches the browser hub')
  c.load = { pickup = { latitude = -34, longitude = 150 }, drop = { latitude = -34, longitude = 151 }, beacon = true }
  T.eq(c:navigationJob().job.activeLeg, 'dropoff', 'picked-up off-road load goes to drop-off')
  T.eq(c:navigationJob().job.dropoff.name, 'Off-road drop', 'off-road destination retained')
  c.load = { contract = 'death_road' }
  T.eq(c:navigationJob().job.activeLeg, 'pickup', 'unstarted contract routes to its start')
  c.load.started = true
  T.eq(c:navigationJob().job.activeLeg, 'dropoff', 'started contract routes to its finish')
  c.load = { from = 'penrith', to = 'bormio', fuelRun = true,
    business = { latitude = 46.46, longitude = 10.37, name = 'Test fuel station' } }
  T.eq(c:navigationJob().job.dropoff.name, 'Test fuel station', 'fuel run uses its actual station')
  local previousId = c:navigationJob().job.id
  c.load = nil
  T.eq(c:navigationJob().job, nil, 'delivery completion clears both pins')
  c.load = { from = 'penrith', to = 'bormio' }
  T.check(c:navigationJob().job.id ~= previousId, 'the next delivery gets a new route identity')
  c.load = { from = 'g_test_origin', to = 'g_test_drop',
    origin = { name = 'Freight origin', type = 'business', latitude = -33.7, longitude = 150.7 },
    destination = { name = 'Freight receiver', type = 'business', latitude = -33.71, longitude = 150.75,
      access = { latitude = -33.711, longitude = 150.752 } } }
  local freight = c:navigationJob().job
  T.eq(freight.pickup.name, 'Freight origin', 'Stickman uses the saved business pickup')
  T.eq(freight.dropoff.name, 'Freight receiver', 'Stickman names the actual receiver')
  T.near(freight.dropoff.longitude, 150.752, 1e-8, 'Stickman shares the roadside drop-off with Earth GPS')

end

T.done('street view')
