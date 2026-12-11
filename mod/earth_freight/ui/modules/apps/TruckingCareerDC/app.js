/* global angular, bngApi */
angular.module('beamng.apps').directive('earthFreightHud', ['$rootScope', function ($rootScope) {
  // What the player was looking at. BeamNG rebuilds the app each time the parts menu or the map
  // closes, so this is kept out here and the new app carries on where the old one was.
  var kept = {
    tab: 'route', introShown: false, intro: { open: false, name: '', steps: false }, shares: {},
    ship: { coords: '', error: null }, last: null, hud: null,
    // The desk: the big window in the middle of the screen with every page of the game. Closed, only the dash shows.
    desk: { open: false }, pageTab: {},
    // The multiplayer server's status for Play online: 'checking', 'online', 'offline' or 'unknown' (not reachable).
    server: { status: 'checking', at: null },
    // Towns already looked up for a real business this game, so each is only asked once.
    businessAsked: {},
    // Whether the jobs board has opened by itself for this stop at a pickup point or fuel depot.
    board: { shown: false }
  }
  var KOFI = 'https://ko-fi.com/madmerick'
  // Play online on the start page. The server sends status.json to its stats repo every few minutes (see the server
  // page, site/index.html); stats older than STALE_MS mean the server is off. Its two links open in the browser.
  var STATS_URL = 'https://raw.githubusercontent.com/MadMerick01/trucking-server-stats/main/status.json'
  var STATS_EVERY_MS = 60000, STALE_MS = 15 * 60000
  var LINKS = {
    server: 'https://madmerick01.github.io/BeamNG-Worldwide-Trucking-Career-Dangerous-Contracts/',
    discord: 'https://discord.gg/eYJCfXNGbP'
  }
  // The help page's text, in help.txt next to this file, read once and kept for the rest of the game.
  var HELP_URL = '/ui/modules/apps/TruckingCareerDC/help.txt'
  // Whether the player has opened the help page yet: until then its ? button glows. Kept in the browser's storage.
  var HELP_SEEN = 'earthFreight.helpSeen'
  kept.help = { sections: [], status: 'none', at: null, seen: false }
  try { kept.help.seen = window.localStorage.getItem(HELP_SEEN) === '1' } catch (e) {}
  // The Town tab's Distance filter, kept the same way: any, short, medium or long.
  var DISTANCE = 'earthFreight.jobDistance'
  var DISTANCES = ['any', 'short', 'medium', 'long']
  var storedDistance = function (fallback) {
    fallback = fallback || 'any'
    try { var v = window.localStorage.getItem(DISTANCE); return DISTANCES.indexOf(v) >= 0 ? v : fallback } catch (e) { return fallback }
  }
  var storeDistance = function (v) { try { window.localStorage.setItem(DISTANCE, v) } catch (e) {} }
  // The Town page's filter chips, kept the same way: all, freight, dangerous, fuel or vip.
  var KIND = 'earthFreight.jobKind'
  var KINDS = ['all', 'freight', 'dangerous', 'vip']
  var storedKind = function () {
    try { var v = window.localStorage.getItem(KIND); return KINDS.indexOf(v) >= 0 ? v : 'all' } catch (e) { return 'all' }
  }
  var storeKind = function (v) { try { window.localStorage.setItem(KIND, v) } catch (e) {} }
  // The km | mi switch: whether the HUD and the game's messages give distances in kilometres or miles. Kept the
  // same way, so it is the player's own on this PC whatever save they load; kilometres until they pick miles.
  // Only the words change: the game, its saves and the server all work in km.
  var UNITS = 'earthFreight.units'
  var storedUnits = function () { try { return window.localStorage.getItem(UNITS) === 'mi' ? 'mi' : 'km' } catch (e) { return 'km' } }
  var storeUnits = function (v) { try { window.localStorage.setItem(UNITS, v) } catch (e) {} }
  var METRES_PER_MILE = 1609.344
  kept.units = storedUnits()
  // Which folding sections the player opened or closed, by name, kept the same way. Nearby and the
  // heli's towns and jobs start open; the rest start closed.
  var FOLDS = 'earthFreight.hudFolds'
  var FOLD_DEFAULTS = { fuelruns: true, nearby: true, helitowns: true, heliboard: true, landrace: true, leaderboard: true, halloffame: true, fleet: true }
  var storedFolds = function () {
    try {
      var v = JSON.parse(window.localStorage.getItem(FOLDS) || '{}')
      var folds = {}
      if (v && typeof v === 'object') for (var k in v) if (typeof v[k] === 'boolean') folds[k] = v[k]
      return folds
    } catch (e) { return {} }
  }
  var storeFolds = function (folds) { try { window.localStorage.setItem(FOLDS, JSON.stringify(folds)) } catch (e) {} }
  // The last Mayday Rescue call the player closed the card for or looked at on its tab, by its round, kept the same way
  // so a call's card doesn't come back after a restart. The next call gets a new card.
  var MAYDAY = 'earthFreight.maydaySeen'
  var storedMayday = function () {
    try { var v = parseInt(window.localStorage.getItem(MAYDAY), 10); return isFinite(v) ? v : null } catch (e) { return null }
  }
  var storeMayday = function (round) { try { window.localStorage.setItem(MAYDAY, String(round)) } catch (e) {} }
  kept.maydaySeen = storedMayday()
  // MadMerick's alert, played once when a new call's card shows.
  var MAYDAY_SOUND = '/ui/modules/apps/TruckingCareerDC/mayday_alert.wav'
  var EMP_SOUND = '/ui/modules/apps/TruckingCareerDC/emp.wav'
  // MadMerick's small alerts: cha-ching for money in, and the EMP reaching full charge.
  var CASH_SOUND = '/ui/modules/apps/TruckingCareerDC/cha_ching.wav'
  var EMP_CHARGED_SOUND = '/ui/modules/apps/TruckingCareerDC/emp_charged.wav'
  // MadMerick's Time Trials start: a beep as each start light comes on, and "lights out and away we go" at GO.
  var LIGHT_SOUND = '/ui/modules/apps/TruckingCareerDC/lights_beep.wav'
  var GO_SOUND = '/ui/modules/apps/TruckingCareerDC/lights_out.wav'
  // And a funny one when a finished run is slower than the player's best.
  var SLOWER_SOUND = '/ui/modules/apps/TruckingCareerDC/slower.wav'
  // And a cheer from the pit wall when it beats the best, or sets the first time on a track.
  var NEW_BEST_SOUND = '/ui/modules/apps/TruckingCareerDC/new_best.wav'
  // The parts bill box. The HUD is hidden while the game's parts menu is open, so Lua sends each new
  // bill here and the box goes on the page itself, over the menu. It stays until the player closes
  // it, Lua says the bill was paid or undone, or the menu closes and the HUD is built again.
  var bill = null
  var closeBill = function () {
    if (bill && bill.parentNode) bill.parentNode.removeChild(bill)
    bill = null
  }
  var line = function (box, text, css) {
    var div = document.createElement('div')
    div.textContent = text
    div.style.cssText = css
    box.appendChild(div)
  }
  var showBill = function (data) {
    closeBill()
    if (typeof document === 'undefined' || !document.body) return
    var gold = data.short ? '#eb5757' : '#f2c94c'
    var box = document.createElement('div')
    box.setAttribute('role', 'alert')
    box.style.cssText = 'position:fixed;top:12%;left:50%;transform:translateX(-50%);z-index:2147483647;' +
      'width:440px;max-width:80vw;padding:14px 18px;background:rgba(12,19,24,.96);color:#f2f6f5;' +
      'border:3px solid ' + gold + ';border-radius:10px;box-shadow:0 0 24px rgba(0,0,0,.7);' +
      'font:15px/1.4 sans-serif;pointer-events:auto;'
    var close = document.createElement('button')
    close.type = 'button'
    close.textContent = 'Close'
    close.style.cssText = 'float:right;margin-left:10px;padding:5px 12px;background:' + gold + ';color:#0c1318;' +
      'font-weight:bold;border:none;border-radius:4px;cursor:pointer;'
    close.onclick = closeBill
    box.appendChild(close)
    line(box, 'PARTS BILL', 'font-weight:bold;letter-spacing:1px;font-size:13px;color:' + gold + ';')
    line(box, String(data.total || ''), 'font-weight:bold;font-size:22px;color:' + gold + ';margin-top:2px;')
    // Each part, as on the Garage tab's bill; just the split when there is no list.
    var lines = Array.isArray(data.lines) ? data.lines : []
    if (!lines.length) line(box, String(data.detail || ''), 'margin-top:4px;')
    lines.forEach(function (l) {
      var row = document.createElement('div')
      row.style.cssText = 'display:flex;gap:8px;margin-top:2px;'
      line(row, String(l.label || ''), 'flex:1;min-width:0;')
      line(row, String(l.amount || ''), '')
      box.appendChild(row)
    })
    if (data.money) line(box, String(data.money), 'font-weight:bold;margin-top:6px;')
    if (data.short) line(box, String(data.short), 'font-weight:bold;color:#eb5757;margin-top:4px;')
    if (data.payWhy) line(box, String(data.payWhy), 'color:#eb5757;margin-top:4px;')
    var serial = parseInt(data.serial, 10)
    var lua = function (body) {
      if (typeof bngApi !== 'undefined' && bngApi.engineLua) bngApi.engineLua('if earthFreight_core then earthFreight_core.' + body + ' end')
    }
    // Pay asks once more, as on the Garage tab, then pays this bill.
    var cost = typeof data.cost === 'number' && isFinite(data.cost) ? data.cost : null
    if (data.payAllowed && serial > 0 && cost !== null) {
      var amount = '$' + Math.round(cost).toLocaleString('en-US')
      var pay = document.createElement('button')
      pay.type = 'button'
      pay.textContent = 'Pay ' + amount
      pay.style.cssText = 'margin-top:10px;padding:7px 14px;background:#f2c94c;color:#0c1318;font-weight:bold;' +
        'border:none;border-radius:4px;cursor:pointer;'
      var asked = false
      pay.onclick = function () {
        if (!asked) { asked = true; pay.textContent = 'Yes, pay ' + amount; return }
        pay.disabled = true
        pay.textContent = 'Paying...'
        lua('payPartsBill(' + serial + ')')
      }
      box.appendChild(pay)
    }
    line(box, String(data.hint || ''), 'margin-top:6px;color:#c9d6d2;font-size:13px;')
    document.body.appendChild(box)
    bill = box
    if (serial > 0) lua('partsBillShown(' + serial + ')')
  }
  // A signal beacon picked up while flying: a box in the middle of the screen, like the parts
  // bill, that closes by itself after BEACON_MS, since a click is awkward with hands on the controls.
  var BEACON_MS = 10000
  var beacon = null
  var closeBeacon = function () {
    if (beacon && beacon.parentNode) beacon.parentNode.removeChild(beacon)
    beacon = null
  }
  var showBeacon = function (data) {
    closeBeacon()
    if (typeof document === 'undefined' || !document.body) return
    var red = '#eb5757'
    var box = document.createElement('div')
    box.setAttribute('role', 'alert')
    box.style.cssText = 'position:fixed;top:12%;left:50%;transform:translateX(-50%);z-index:2147483647;' +
      'width:440px;max-width:80vw;padding:14px 18px;background:rgba(12,19,24,.96);color:#f2f6f5;' +
      'border:3px solid ' + red + ';border-radius:10px;box-shadow:0 0 24px rgba(0,0,0,.7);' +
      'font:15px/1.4 sans-serif;pointer-events:auto;cursor:pointer;'
    line(box, String(data.title || ''), 'font-weight:bold;letter-spacing:1px;font-size:13px;color:' + red + ';')
    line(box, String(data.text || ''), 'margin-top:4px;')
    line(box, 'Click to close.', 'margin-top:6px;color:#c9d6d2;font-size:12px;')
    box.onclick = closeBeacon
    document.body.appendChild(box)
    beacon = box
    setTimeout(function () { if (beacon === box) closeBeacon() }, BEACON_MS)
  }
  // The panel over the game's tuning screen, opened from pit prep's Tune the car: a reminder to press Apply, and Back to
  // grid, which closes the tuning screen in one go and puts the player back in the race car with pit prep open. The HUD
  // is hidden while the menu is open, so it goes on the page itself, like the parts bill, about a quarter of the way
  // down so the car in the middle stays in view. It goes when the tuning screen closes (Lua says so) or the HUD is built
  // again.
  var tunePanel = null
  var closeTunePanel = function () {
    if (tunePanel && tunePanel.parentNode) tunePanel.parentNode.removeChild(tunePanel)
    tunePanel = null
  }
  var showTunePanel = function () {
    closeTunePanel()
    if (typeof document === 'undefined' || !document.body) return
    var gold = '#f2c94c'
    var box = document.createElement('div')
    box.setAttribute('role', 'dialog')
    box.setAttribute('aria-label', 'Tuning the race car')
    box.style.cssText = 'position:fixed;top:25%;left:50%;transform:translate(-50%,-50%);z-index:2147483647;' +
      'width:460px;max-width:80vw;padding:12px 18px;background:rgba(10,14,18,.95);color:#f2f6f5;' +
      'border:2px solid ' + gold + ';border-radius:12px;box-shadow:0 12px 50px rgba(0,0,0,.85);' +
      'font:15px/1.4 sans-serif;pointer-events:auto;text-align:center;'
    line(box, 'PIT PREP \u00b7 TUNING', 'font-weight:900;font-style:italic;letter-spacing:3px;font-size:14px;color:' + gold + ';')
    line(box, 'Press Apply in the tuning screen to keep your changes.', 'font-weight:bold;font-size:16px;margin-top:4px;')
    line(box, 'Tuning is free, as often as you like.', 'color:#c9d6d2;font-size:12px;margin-top:2px;')
    var back = document.createElement('button')
    back.type = 'button'
    back.textContent = 'Back to grid'
    back.style.cssText = 'margin-top:10px;padding:8px 28px;background:' + gold + ';color:#0c1318;font-weight:900;' +
      'font-size:17px;letter-spacing:1px;border:none;border-radius:6px;cursor:pointer;'
    back.onclick = function () {
      closeTunePanel()
      if (typeof bngApi !== 'undefined' && bngApi.engineLua) {
        bngApi.engineLua("if guihooks then guihooks.trigger('ChangeState', {state = 'play'}) end")
      }
    }
    box.appendChild(back)
    document.body.appendChild(box)
    tunePanel = box
  }
  $rootScope.$on('EarthFreightTunePanel', function (event, data) { if (!data || !data.open) closeTunePanel() })
  $rootScope.$on('EarthFreightBeacon', function (event, data) { if (data) showBeacon(data) })
  $rootScope.$on('EarthFreightPartsBill', function (event, data) {
    if (data && data.open) showBill(data); else closeBill()
  })
  return {
    templateUrl: '/ui/modules/apps/TruckingCareerDC/app.html',
    replace: true,
    link: function (scope, element) {
      'use strict'
      // Built again once the game's menus close: the HUD shows the bill from here, and the tuning screen is shut.
      closeBill()
      closeTunePanel()
      var disposed = false
      var lastMessage = Date.now()
      scope.data = { state: 'EARTH_UNAVAILABLE', stateLabel: 'WAITING FOR EARTH FREIGHT SIM', saveAllowed: false }
      var call = function (command) {
        if (typeof bngApi !== 'undefined' && bngApi.engineLua) bngApi.engineLua(command)
      }
      var core = function (body) { call('if earthFreight_core then earthFreight_core.' + body + ' end') }
      // Opens the game's big map (as M does), which BeamNG.Earth's level replaces with its own world map.
      var openBigMap = function () {
        call('if freeroam_bigMapMode then if freeroam_bigMapMode.enterBigMap then pcall(freeroam_bigMapMode.enterBigMap, {instant = true}) ' +
          'elseif freeroam_bigMapMode.toggleBigMap then pcall(freeroam_bigMapMode.toggleBigMap) end end')
      }
      var mount = function (on) {
        core('uiMounted(' + (on ? 'true' : 'false') + ')')
        // The game's own messages follow the km | mi switch too. They start in km, so on miles the game hears it
        // again with each heartbeat (it forgets when its Lua reloads).
        if (on && kept.units === 'mi') core("setUnits('mi')")
      }
      // Each part of the game is a tab: one view on one of the desk's pages.
      scope.tabs = [{ id: 'route', label: 'Route' }, { id: 'town', label: 'Town' }, { id: 'garage', label: 'Garage' },
        { id: 'relocate', label: 'Relocate' }, { id: 'heli', label: 'Heli' }, { id: 'home', label: 'Base' },
        { id: 'streetview', label: 'Street View' }, { id: 'radio', label: 'Radio' }, { id: 'stickman_gps', label: 'Stickman GPS' }, { id: 'mayday', label: 'Mayday Rescue' },
        { id: 'race', label: 'Land Race' }, { id: 'trials', label: 'Time Trials' }]
      // The desk's pages, down its left side. A page with more than one tab shows them as buttons along its top.
      scope.pages = [{ id: 'jobs', label: 'Jobs', tabs: ['town', 'route'] }, { id: 'travel', label: 'Relocate', tabs: ['relocate', 'heli'] },
        { id: 'garage', label: 'Garage', tabs: ['garage'] }, { id: 'base', label: 'Base', tabs: ['home'] },
        { id: 'trials', label: 'Time Trials', tabs: ['trials'] }, { id: 'race', label: 'Land Race', tabs: ['race'] },
        // Mayday Rescue's page only shows while the server has a call out.
        { id: 'mayday', label: 'Mayday Rescue', tabs: ['mayday'] },
        { id: 'streetview', label: 'Street View', tabs: ['streetview'] }, { id: 'radio', label: 'Radio', tabs: ['radio'] },
        { id: 'stickman_gps', label: 'Stickman GPS', tabs: ['stickman_gps'] }]
      // Mayday Rescue is a server event: its tab only shows while the server has a call out.
      scope.tabShown = function (id) { return id !== 'mayday' || !!(scope.data && scope.data.mayday) }
      scope.tab = kept.tab
      var seeMayday = function (call) {
        if (!call || typeof call.round !== 'number' || kept.maydaySeen === call.round) return
        kept.maydaySeen = call.round
        storeMayday(call.round)
      }
      scope.setTab = function (id) {
        scope.tab = kept.tab = id
        var page = scope.pageOf(id)
        if (page) kept.pageTab[page] = id
        if (id === 'mayday' && scope.data && kept.desk.open) seeMayday(scope.data.mayday)
      }
      var byId = {}
      scope.tabs.forEach(function (t) { byId[t.id] = t })
      scope.pageOf = function (id) {
        for (var i = 0; i < scope.pages.length; i++) if (scope.pages[i].tabs.indexOf(id) >= 0) return scope.pages[i].id
        return null
      }
      // A page's tabs that show now: the Town tab only in a town, Mayday Rescue only while the server has a call.
      scope.pageTabs = function (pageId) {
        var page = scope.pages.filter(function (p) { return p.id === pageId })[0]
        if (!page) return []
        var d = scope.data || {}
        return page.tabs.filter(function (id) { return scope.tabShown(id) && (id !== 'town' || scope.hasTownPage(d)) }).map(function (id) { return byId[id] })
      }
      scope.pageShown = function (page) { return scope.pageTabs(page.id).length > 0 }
      scope.pageAlert = function (page) { return page.tabs.some(function (id) { return scope.tabAlert(id) }) }
      // A page opens on the tab the player last had there, or its first one.
      scope.setPage = function (page) {
        var shown = scope.pageTabs(page.id).map(function (t) { return t.id })
        if (!shown.length) return
        var last = kept.pageTab[page.id]
        scope.setTab(shown.indexOf(last) >= 0 ? last : shown[0])
      }
      // The help section for each tab, for the desk's ? button.
      var HELP_FOR = { route: 'route', town: 'jobs', garage: 'car', relocate: 'relocate', heli: 'heli', home: 'base',
        streetview: 'extras', radio: 'extras', stickman_gps: 'extras', mayday: 'mayday', race: 'online', trials: 'trials' }
      scope.helpFor = function (id) { return HELP_FOR[id] || 'start' }
      // Marks a tab that has something waiting for the player.
      // A trailer with the load in it that isn't hitched (deliveries wait for it), or one coming back after a fall.
      var trailerStuck = function (d) {
        var t = d && d.trailer && d.trailer.owned
        if (!t) return ''
        if (t.returning) return 'returning'
        return t.out && !t.hitched && t.loaded ? 'unhitched' : ''
      }
      var corpAsks = function (d) {
        var c = d && d.home && d.home.owned && d.home.owned.corp
        return c && c.requests ? c.requests.length : 0
      }
      var lowFuel = function (d) { return !!(d && d.fuel && d.fuel.capacity > 0 && d.fuel.litres / d.fuel.capacity < 1 / 6) }
      var alerts = {
        route: function (d) {
          return !!d.resume || !!d.stranded || !!(d.shortages && d.shortages.length) ||
            !!(d.load && d.load.drop && d.load.drop.delivery && d.load.drop.delivery.allowed) ||
            !!(d.beacon && d.beacon.pickUpAllowed)
        },
        town: function (d) {
          var t = d.town
          if (!t) return false
          if (t.delivery && t.delivery.allowed) return true
          return !d.load && (t.jobs || []).some(function (j) { return j.allowed })
        },
        garage: function (d) {
          return !!d.partsChange || !!d.carChange || d.repairOwed > 0 || !!d.puncture || !!d.insurance ||
            !!(d.tow && d.tow.owed > 0) || !!trailerStuck(d)
        },
        // Truckers asking to join the player's corp, online.
        home: function (d) { return corpAsks(d) > 0 },
        relocate: function (d) { return !!(d.shipping && d.shipping.booking) },
        heli: function (d) { return !!(d.heli && d.heli.hired && d.beacon) },
        // A new Mayday Rescue call, until the player has looked at it.
        mayday: function (d) { return !!(d.mayday && d.mayday.open && kept.maydaySeen !== d.mayday.round) }
      }
      scope.tabAlert = function (id) { return !!alerts[id] && alerts[id](scope.data || {}) }
      // The dash's Desk button has a dot: red for bad news, gold for anything a
      // tab marks, so the player can tell from the button alone that the desk has something for them.
      if (!kept.hud) kept.hud = {}
      scope.hud = kept.hud
      // BeamNG keeps the app's box at its full layout size and outlines it, so a minimised HUD
      // would leave an empty frame. The box shrinks to the button, and gets its size back on open.
      var box = element && element[0] && element[0].parentElement
      var boxSize = null
      var fitBox = function (small) {
        if (!box || !box.style) return
        if (small && !boxSize) {
          boxSize = { width: box.style.width, height: box.style.height }
          box.style.width = 'auto'; box.style.height = 'auto'
        } else if (!small && boxSize) {
          box.style.width = boxSize.width; box.style.height = boxSize.height
          boxSize = null
        }
      }
      // The dash is all that stays in the app's box: the desk, the start page and the help have their own windows in the
      // middle of the screen. So the box always shrinks to the dash.
      var fit = function () { fitBox(true) }
      scope.desk = kept.desk
      var placingDepot = function (d) { return !!(d && d.home && d.home.physical && d.home.physical.preview) }
      scope.openDesk = function (id) {
        if (placingDepot(scope.data)) return

        if (id && scope.tabs.some(function (t) { return t.id === id })) scope.setTab(id)
        kept.desk.open = true
        if (scope.tab === 'mayday' && scope.data) seeMayday(scope.data.mayday)
      }
      scope.closeDesk = function () { kept.desk.open = false }
      // Stuck? on the dash opens a card under it with Recover rig and the tow. On foot, the card stays up by itself,
      // so Tow car here is always to hand.
      if (!kept.stuck) kept.stuck = { open: false }
      scope.stuck = kept.stuck
      scope.stuckButton = function (d) { d = d || scope.data; return !!(d && (d.recover || d.tow)) }
      scope.toggleStuck = function () { kept.stuck.open = !kept.stuck.open }
      scope.stuckCard = function (d) {
        d = d || scope.data
        if (!d || !scope.stuckButton(d)) return false
        return !!(d.tow && d.tow.onFoot) || kept.stuck.open
      }
      scope.deskBackdrop = function (event) { if (event && event.target === event.currentTarget) scope.closeDesk() }
      scope.hudAlert = function (d) {
        d = d || scope.data || {}
        if (d.flash && (d.flash.kind === 'cancelled' || d.flash.kind === 'puncture')) return 'bad'
        if (scope.maydayCard(d)) return 'mayday'
        if (scope.thiefCard(d) && !scope.robberyGood(d.thief)) return 'bad'
        if (d.admin && d.admin.drive) return 'bad'
        for (var id in alerts) if (alerts[id](d)) return 'waiting'
        return ''
      }
      // At the drop-off and stopped, so Deliver (or Pick it up) works: the player hears a chime, and a
      // minimised HUD's button flashes until they do it.
      scope.atDestination = function (d) {
        d = d || scope.data || {}
        return !!(d.town && d.town.delivery && d.town.delivery.allowed) ||
          !!(d.load && d.load.drop && d.load.drop.delivery && d.load.drop.delivery.allowed) ||
          !!(d.load && d.load.business && d.load.business.delivery && d.load.business.delivery.allowed) ||
          !!(d.beacon && d.beacon.pickUpAllowed)
      }
      // Two short rising notes, made here so the mod needs no sound files. Where the game has no
      // Web Audio it stays quiet; the flashing button still shows it.
      var chime = function () {
        kept.chimes = (kept.chimes || 0) + 1
        try {
          var Context = typeof window !== 'undefined' && (window.AudioContext || window.webkitAudioContext)
          if (!Context) return
          var audio = kept.audio || (kept.audio = new Context())
          if (audio.resume) audio.resume()
          var start = audio.currentTime
          ;[[880, 0], [1318.5, 0.16]].forEach(function (note) {
            var tone = audio.createOscillator(), level = audio.createGain()
            tone.type = 'sine'; tone.frequency.value = note[0]
            level.gain.setValueAtTime(0.0001, start + note[1])
            level.gain.exponentialRampToValueAtTime(0.25, start + note[1] + 0.02)
            level.gain.exponentialRampToValueAtTime(0.0001, start + note[1] + 0.5)
            tone.connect(level); level.connect(audio.destination)
            tone.start(start + note[1]); tone.stop(start + note[1] + 0.55)
          })
        } catch (e) {}
      }
      scope.chimes = function () { return kept.chimes || 0 }
      // The Mayday Rescue card: a call is out that the player hasn't closed the card for or looked at, and they aren't
      // on a run. It hangs under the minimised strip, or sits above the tabs, and waits for the start page to close.
      scope.maydayCard = function (d) {
        d = d || scope.data || {}
        var m = d.mayday
        return !!(m && m.open && !m.running && kept.maydaySeen !== m.round && !(scope.intro && scope.intro.open))
      }
      // The base thief: the card shows while a theft is on, with Chase and then the EMP.
      scope.thiefCard = function (d) {
        d = d || scope.data || {}
        return !!(d.thief && d.thief.phase && !(scope.intro && scope.intro.open))
      }
      // The card's heading: what to do, or how it ended.
      scope.thiefTitle = function (t) {
        if (!t) return ''
        var who = t.road ? 'ROBBER' : 'THIEF'
        if (t.phase === 'caught' || (t.phase === 'over' && t.outcome === 'caught')) return who + ' CAUGHT'
        if (t.phase === 'over' && t.outcome === 'dropped') return 'THE THIEF DROPPED IT'
        if (t.phase === 'over') return 'THE ' + who + ' GOT AWAY'
        if (t.phase === 'return') return 'BACK TO YOUR JOB'
        if (t.phase === 'chasing') return 'CATCH THE ' + who
        return 'THIEF AT YOUR BASE'
      }
      var dollars = function (n) { return '$' + Math.round(n || 0).toLocaleString('en-US') }
      // The money, big on the card: what was taken while it's on, what came back once it's over.
      scope.robberyMoney = function (t) {
        if (!t || !t.phase) return null
        if (t.phase === 'caught' || ((t.phase === 'over' || t.phase === 'return') && t.paid)) {
          return { good: true, text: '+' + dollars(t.paid) + (t.outcome === 'dropped' ? ' BACK' : ' WON BACK') }
        }
        if ((t.phase === 'over' || t.phase === 'return') && t.outcome) return { good: false, text: '-' + dollars(t.amount) + ' GONE' }
        if (t.phase === 'return') return null
        return t.amount ? { good: false, text: '-' + dollars(t.amount) + ' TAKEN' } : null
      }
      scope.robberyGood = function (t) { var m = scope.robberyMoney(t); return !!(m && m.good) }
      scope.thiefChase = function () { if (scope.data && scope.data.thief && scope.data.thief.chaseAllowed) core('thiefChase()') }
      // Chase in a parked car: by its slot number, a whole number only.
      scope.thiefChaseIn = function (car) {
        var t = scope.data && scope.data.thief
        if (!t || !t.chaseAllowed || !car || !car.allowed || car.index !== Math.floor(car.index) || car.index < 1) return
        core('thiefChase(' + car.index + ')')
      }
      scope.thiefGoBack = function () { if (scope.data && scope.data.thief && scope.data.thief.phase === 'return' && scope.data.thief.returnAllowed) core('thiefGoBack()') }
      scope.thiefLetGo = function () { if (scope.data && scope.data.thief && scope.data.thief.phase === 'stolen') core('thiefLetGo()') }
      scope.empThief = function () { if (scope.data && scope.data.thief && scope.data.thief.phase === 'chasing') core('empThief()') }
      // The road robber's "Road robbers" switch, offered in single player only. There is no ROB ME or Get robbed
      // button any more (MadMerick, 23 Nov): players pressed them over and over to farm money.
      scope.setRobbersOn = function (on) { if (scope.data && scope.data.robMe && scope.data.robMe.canSwitch) core('setRobbersOn(' + (on ? 'true' : 'false') + ')') }
      // The admin robber (the server's admins only): Rob a player from the list, and Stop.
      scope.adminRob = function (p) { if (p && p.allowed && typeof p.id === 'number') core('adminRob(' + Math.floor(p.id) + ')') }
      scope.adminEmp = function () { var d = scope.data && scope.data.admin && scope.data.admin.drive; if (d && d.emp && d.emp.ready) core('adminEmp()') }
      scope.adminStop = function () { if (scope.data && scope.data.admin && scope.data.admin.drive && scope.data.admin.drive.stopAllowed) core('adminStop()') }
      // The EMP button: grey and filling while it charges, then green IN RANGE or yellow OUT OF RANGE with the distance.
      scope.empLabel = function (e) {
        if (!e) return 'EMP'
        if (!e.ready) return 'EMP charging ' + e.chargeLeft + ' s'
        if (e.inRange) return 'EMP \u00b7 IN RANGE'
        return 'EMP \u00b7 OUT OF RANGE' + (e.metres != null ? ' \u00b7 ' + e.metres + ' m' : '')
      }
      scope.empStyle = function (e) {
        if (!e) return { background: '#f2c94c', border: '1px solid #f2c94c' }
        if (!e.ready) {
          var p = Math.max(0, Math.min(100, e.charged || 0))
          return { background: 'linear-gradient(90deg, #8fa39d ' + p + '%, #3a4744 ' + p + '%)', border: '1px solid #8fa39d', opacity: 0.9 }
        }
        if (e.inRange) return { background: '#6fcf97', border: '1px solid #6fcf97' }
        return { background: '#f2c94c', border: '1px solid #f2c94c' }
      }
      scope.closeMaydayCard = function () { if (scope.data) seeMayday(scope.data.mayday) }
      scope.openMaydayCard = function () {
        if (!scope.data || !scope.data.mayday) return
        scope.openDesk('mayday')
      }
      // The alert sound, once for each call's card. Where the game can't play it, the chime stands in.
      var maydayAlert = function () {
        kept.maydayAlerts = (kept.maydayAlerts || 0) + 1
        try {
          if (typeof Audio === 'undefined') return chime()
          var sound = new Audio(MAYDAY_SOUND)
          sound.volume = 0.6
          var played = sound.play()
          if (played && played.catch) played.catch(function () { chime() })
        } catch (e) { chime() }
      }
      scope.maydayAlerts = function () { return kept.maydayAlerts || 0 }
      // A new alert's card hangs under the dash, where it shows by itself. The desk covers the middle of the screen, so
      // it closes for the alert, and its page goes back to the top for when it opens again.
      var toTop = function () {
        if (!kept.desk.open) return
        kept.desk.open = false
        kept.toTops = (kept.toTops || 0) + 1
        var page = deskPage && deskPage.querySelector ? deskPage.querySelector('.ef-panel') : null
        if (!page) return
        try {
          if (typeof page.scrollTo === 'function') page.scrollTo({ top: 0, behavior: 'smooth' })
          else page.scrollTop = 0
        } catch (e) { try { page.scrollTop = 0 } catch (e2) {} }
      }
      scope.toTops = function () { return kept.toTops || 0 }
      // The EMP sound: once each time Lua counts one more (the player fired, or a robber's EMP hit them).
      // Loaded as the HUD starts, so the first EMP plays straight away: a sound only fetched when it is needed missed it.
      // Each loaded as the HUD starts, so the first one plays straight away: a sound only fetched when it is needed missed it.
      var preloaded = {}
      var loadSound = function (path, volume) {
        if (preloaded[path] || typeof Audio === 'undefined') return preloaded[path] || null
        try {
          var sound = new Audio(path)
          sound.preload = 'auto'
          sound.volume = volume
          if (typeof sound.load === 'function') sound.load()
          preloaded[path] = sound
        } catch (e) { return null }
        return preloaded[path]
      }
      // A sound that would not play is written to the game's log (beamng.log), with why, so it can be found.
      var soundFailed = function (path, e) {
        var name = String(path).split('/').pop().replace(/[^a-z0-9_.]/gi, '')
        var why = String((e && (e.name || e.message)) || e || 'unknown').replace(/[^a-z0-9 _.:-]/gi, '').slice(0, 80)
        call("log('W', 'earthFreight', 'HUD sound " + name + " did not play: " + why + "')")
      }
      var playSound = function (path, volume) {
        try {
          var sound = loadSound(path, volume)
          if (!sound) return
          // From the start again, even if the last one is still playing.
          try { sound.currentTime = 0 } catch (e) {}
          var played = sound.play()
          if (played && played.catch) played.catch(function (e) { soundFailed(path, e) })
        } catch (e) { soundFailed(path, e) }
      }
      // The race sounds: a new player each time, the way the Mayday alert plays (which is heard in game), so a beep is
      // never held up by the last one or by a player made before the race car came out. The copy loaded as the HUD
      // starts keeps the file ready.
      var playRaceSound = function (path, volume) {
        if (typeof Audio === 'undefined') return
        try {
          var sound = new Audio(path)
          sound.volume = volume
          var played = sound.play()
          if (played && played.catch) played.catch(function (e) { soundFailed(path, e) })
        } catch (e) { soundFailed(path, e) }
      }
      loadSound(EMP_SOUND, 0.8)
      loadSound(CASH_SOUND, 0.6)
      loadSound(EMP_CHARGED_SOUND, 0.6)
      loadSound(LIGHT_SOUND, 0.8)
      loadSound(GO_SOUND, 0.9)
      loadSound(SLOWER_SOUND, 0.9)
      loadSound(NEW_BEST_SOUND, 0.9)
      var empBang = function () {
        kept.empBangs = (kept.empBangs || 0) + 1
        playSound(EMP_SOUND, 0.8)
      }
      // Cha-ching: once each time Lua counts money earned or won back.
      var cashIn = function () {
        kept.cashIns = (kept.cashIns || 0) + 1
        playSound(CASH_SOUND, 0.6)
      }
      scope.cashIns = function () { return kept.cashIns || 0 }
      // The EMP button going from charging to ready, on the chase card or the admin robber's card.
      var empReady = function (d) {
        var e = d && ((d.thief && d.thief.emp) || (d.admin && d.admin.drive && d.admin.drive.emp))
        return e ? (e.ready ? 'ready' : 'charging') : null
      }
      var empCharged = function () {
        kept.empCharges = (kept.empCharges || 0) + 1
        playSound(EMP_CHARGED_SOUND, 0.6)
      }
      scope.empCharges = function () { return kept.empCharges || 0 }
      scope.empBangs = function () { return kept.empBangs || 0 }
      // Opens a tab when its bill, town or coordinates first appear; the player can switch away after.
      var autoOpen = [
        ['garage', function (d) { return !!d.carChange }], ['garage', function (d) { return !!d.partsChange }],
        ['garage', function (d) { return !!d.insurance }],
        ['heli', function (d) { return !!(d.heli && d.heli.hired) }],
        ['mayday', function (d) { return !!(d.mayday && d.mayday.running) }],
        ['town', function (d) { return !!d.town }], ['route', function (d) { return !!d.resume || !!d.startHereAllowed || !!d.stranded }]
      ]
      var urgent = function (d) { return !!(d.partsChange || d.carChange || d.insurance || d.stranded) }
      var follow = function (previous, next) {
        // The start page opens once on a new game or on loading a save, until the player is there.
        if (next.arrived || (previous.mode && previous.mode !== next.mode)) kept.introShown = false
        if (scope.atDestination(next) && !scope.atDestination(previous)) chime()
        // Only a new one: never for the count a rebuilt HUD first sees.
        if (previous && typeof previous.empSound === 'number' && next.empSound > previous.empSound) empBang()
        if (previous && typeof previous.cashSound === 'number' && next.cashSound > previous.cashSound) cashIn()
        if (empReady(previous) === 'charging' && empReady(next) === 'ready') empCharged()
        // Reading the Mayday Rescue page when a new call comes in: it is seen there, so the desk stays open.
        if (scope.tab === 'mayday' && next.mayday && kept.desk.open) seeMayday(next.mayday)
        if (scope.maydayCard(next) && kept.maydayRung !== next.mayday.round) {
          kept.maydayRung = next.mayday.round
          maydayAlert()
          toTop()
        }
        // A thief at the player's base or a road robber's hit rings the Mayday alert too, once as it happens (not for one
        // a rebuilt HUD first sees).
        var stolen = function (d) {
          return !!(d && d.thief && ((d.thief.phase === 'stolen' && !d.thief.road) || (d.thief.road && d.thief.phase === 'chasing')))
        }
        if (previous && previous.state && stolen(next) && !stolen(previous)) { maydayAlert(); toTop() }
        if ((next.mode === 'start' || next.mode === 'resume') && !next.arrived && !kept.introShown) {
          kept.introShown = true; scope.openIntro(next)
        }
        // A bill, an insurance offer or being stranded needs the HUD, so the start page makes way.
        if (scope.intro.open && urgent(next) && !urgent(previous)) scope.closeIntro()
        if (kept.help.at && urgent(next) && !urgent(previous)) scope.closeHelp()
        if (placingDepot(next)) {
          if (!placingDepot(previous)) kept.restoreDeskAfterDepot = kept.desk.open
          scope.closeDesk()
          return
        }
        if (placingDepot(previous) && kept.restoreDeskAfterDepot) {
          kept.restoreDeskAfterDepot = false
          scope.setTab('base')
          kept.desk.open = true
          return
        }
        // The jobs board is on the desk's Town page. Stopping at a pickup point or fuel depot with no job opens it there,
        // once for each stop; taking a job closes the desk so the player can drive.
        if (!scope.boardButton(next)) kept.board.shown = false
        else if ((next.stopped || next.onFoot) && !kept.board.shown && !scope.intro.open && !kept.desk.open) {
          scope.openBoard(next)
          return
        }
        if (next.load && !previous.load && kept.desk.open && scope.tab === 'town') scope.closeDesk()
        // A time trial's start lights: the desk and the help close so the lights and the road are clear.
        // The pit prep screen at the start, and later the start lights: the desk and the help make way, so the screen,
        // the lights and the road are clear.
        var clear = function (d) { var r = d && d.trials && d.trials.run; return !!(r && (r.pickTyres || r.state === 'staged')) }
        if (clear(next) && !clear(previous)) { if (kept.desk.open) scope.closeDesk(); if (kept.help.at) scope.closeHelp() }
        for (var i = 0; i < autoOpen.length; i++) {
          if (autoOpen[i][1](next) && !autoOpen[i][1](previous)) {
            scope.setTab(autoOpen[i][0])
            // A bill or an insurance offer needs the player, so the desk opens on the Garage for it. The rest only
            // light the dash's dot: their cards show under the dash by themselves.
            if (autoOpen[i][0] === 'garage') scope.openDesk()
            return
          }
        }
        if (scope.tab === 'town' && !scope.hasTownPage(next)) scope.setTab('route')
        if (scope.tab === 'mayday' && !next.mayday) scope.setTab('route')
      }
      // The start page: the player's name, how to play, their truck and their career. It fills a big
      // window in the middle of the screen, so it is moved onto the page body, out of the small app
      // box, and the HUD is hidden until Back to the road. Parts bills and beacons still show over it.
      scope.intro = kept.intro
      var startPage = element && element[0] && element[0].querySelector ? element[0].querySelector('.ef-start') : null
      if (startPage && typeof document !== 'undefined' && document.body) document.body.appendChild(startPage)
      // The help page is moved onto the page body the same way, so it can fill the middle of the screen.
      var helpPage = element && element[0] && element[0].querySelector ? element[0].querySelector('.ef-help') : null
      if (helpPage && typeof document !== 'undefined' && document.body) document.body.appendChild(helpPage)
      // Freight guidance takes priority on the strip while the truck is empty.
      scope.pickupStrip = function (d) {
        if (!d || d.load) return null
        var localPickup = d.town && d.town.pickup
        if (localPickup && localPickup.inZone) return null
        var p = d.freightCompass || localPickup
        return p && !p.inZone && p.distanceMetres != null ? p : null
      }
      // The jobs board: at a town's pickup point or a fuel depot with no job on, the desk's Town page shows it, with a
      // Take job (or Load) button and a Load slider on each. It is the only place jobs and fuel runs are taken; away
      // from the pickup point the Town page just lists them. The pop-ups and the big button are moved onto the page
      // body the same way.
      var boardPage = element && element[0] && element[0].querySelector ? element[0].querySelector('.ef-board') : null
      if (boardPage && typeof document !== 'undefined' && document.body) document.body.appendChild(boardPage)
      // The desk, moved onto the page body the same way.
      var deskPage = element && element[0] && element[0].querySelector ? element[0].querySelector('.ef-desk') : null
      if (deskPage && typeof document !== 'undefined' && document.body) document.body.appendChild(deskPage)
      var placementPanel = element && element[0] && element[0].querySelector ? element[0].querySelector('.ef-placement') : null
      if (placementPanel && typeof document !== 'undefined' && document.body) document.body.appendChild(placementPanel)
      scope.hasTownPage = function (d) { return !!(d && (d.town || d.fuelRuns || d.powerRuns || d.vip && d.vip.waiting || d.load)) }
      scope.board = kept.board
      scope.boardTown = function (d) {
        var t = d && d.town
        return !!(t && t.jobs && t.pickup && t.pickup.inZone && !d.load &&
          (!d.onFoot || (t.business && t.pickup.door && !t.takeProblem)))
      }
      scope.boardFuel = function (d) {
        var f = d && d.fuelRuns
        return !!(f && f.hub && f.atDepot && !d.onFoot && !d.load && f.runs)
      }
      // Power runs: stopped at a source's place, with runs from it to load (powerruns.lua).
      scope.powerSourceAt = function (d) {
        var p = d && d.powerRuns, list = (p && p.sources) || []
        for (var i = 0; i < list.length; i++) if (list[i].id === p.atSource) return list[i]
        return null
      }
      scope.boardPowerRuns = function (d) {
        var p = d && d.powerRuns
        if (!p || !p.atSource) return []
        return (p.runs || []).filter(function (r) { return r.source === p.atSource })
      }
      scope.boardPower = function (d) {
        return !!(d && !d.load && scope.boardPowerRuns(d).length)
      }
      // Not over a garage bill or while stranded, when no job can be taken anyway. An insurance offer after a crash
      // doesn't stop it: jobs can still be taken with a damaged car, so the button stays.
      scope.boardButton = function (d) {
        return !!d && d.state === 'READY' && !d.partsChange && !d.carChange && !d.stranded &&
          (scope.boardTown(d) || scope.boardFuel(d) || scope.boardPower(d))
      }
      // The board's name: the town, or the fuel depot when the player is only there.
      scope.boardName = function (d) {
        if (scope.boardTown(d)) return d.town.name
        var f = d && d.fuelRuns
        if (scope.boardPower(d) && !scope.boardFuel(d)) return scope.powerSourceAt(d).name
        if (!f || !f.hub) return ''
        return f.depot ? f.depot.name + ', ' + f.hub.name : f.hub.name + ' fuel depot'
      }
      scope.openBoard = function (d) {
        d = d || scope.data
        if (!scope.boardButton(d)) return
        kept.board.shown = true
        scope.openDesk('town')
        var stop = scope.boardTown(d) ? d.town : scope.boardFuel(d) ? d.fuelRuns.hub : scope.powerSourceAt(d)
        if (stop && plainId(stop.id)) core("freightBoardOpened('" + stop.id + "')")
      }
      scope.gpsToPickup = function () {
        var p = scope.data && scope.data.town && scope.data.town.pickup
        if (p && p.gpsAllowed) core('gpsToPickup()')
      }
      scope.gpsToDelivery = function () {
        var d = scope.data
        if (d && d.gpsAllowed && d.load && !d.load.drop) core('gpsToDelivery()')
      }
      fit()
      scope.openIntro = function (d) {
        if (scope.closeHelp) scope.closeHelp()
        if (loadHelp) loadHelp()
        scope.intro.name = ((d || scope.data || {}).playerName) || ''
        scope.intro.open = true
        fit()
        checkServer()
      }
      // Letters in any alphabet, digits, spaces, dots, apostrophes and hyphens; at most 20 of them.
      var notInName
      try { notInName = new RegExp("[^\\p{L}\\p{M}\\p{N} .'-]", 'gu') } catch (e) { notInName = /[^A-Za-z0-9\u00C0-\u024F .'-]/g }
      scope.cleanName = function (text) {
        var name = String(text == null ? '' : text).replace(notInName, '').replace(/\s+/g, ' ').trim()
        return Array.from(name).slice(0, 20).join('').trim()
      }
      scope.closeIntro = function () {
        var name = scope.cleanName(scope.intro.name)
        if (name !== ((scope.data && scope.data.playerName) || '')) core('setPlayerName("' + name + '")')
        scope.typing(false)
        scope.intro.open = false
        fit()
        scope.cancelNewGame()
      }
      // Choose my start on the map: the page closes and the BeamNG.Earth map opens. On Earth's level,
      // Earth puts its own world map in place of the game's big map, so opening the big map (as M
      // does) opens Earth's. Guarded, so a game without it only closes the page.
      scope.openMap = function () {
        scope.closeIntro()
        openBigMap()
      }
      // The Rust Bucket to Rig line: where the car's marker sits, and what it says under it.
      scope.climbAt = function (share) { return Math.round(Math.max(0, Math.min(1, Number(share) || 0)) * 100) + '%' }
      scope.climbLabel = function (share) {
        share = Number(share) || 0
        return share >= 1 ? 'You drive a rig.' : share < 0.05 ? 'Still a rust bucket.' : Math.round(share * 100) + '% of the way to a rig'
      }
      // Loaded from a save and not back at it yet: the start page shows where to go.
      scope.returning = function (d) { return !!d && d.mode === 'resume' && !d.arrived && !!d.resume }
      // A new game that has not reached the start town yet: nothing to show or start over.
      scope.firstLaunch = function (d) { return !!d && d.mode === 'start' && !d.arrived }
      // The start page's How to play steps are the help page's Getting started points, from help.txt. These are
      // only shown if help.txt can't be read; edit help.txt, not these.
      var FALLBACK_STEPS = [
        'Choose where you start: open the BeamNG.Earth map, find anywhere on Earth, such as your home town, and teleport there. Then press Start here: your starter car is waiting.',
        'Fit a radiator first: the starter car needs one. Press Dispatch on the dash, then Buy parts on the Garage page, fit one and pay there.',
        'Then fit cargo boxes: the starter car only has its boot, which takes 2 slots. In Buy parts, put Cargo Load boxes in the rear seat slot to start. More boxes carry bigger loads, and bigger loads pay more.',
        'Drive to a town\'s pickup point near its middle: the needle on the dash points the way. Stop within {pickupMetres} m of it and the jobs board opens on Dispatch. Pick a job and press Take job: it fills your car.',
        'Follow the GPS to the drop-off, stop there and press the big Deliver button in the middle of the screen to get paid in full.',
        'The game saves itself when you stop after a delivery, a purchase, a repair or a relocation. Press Save to keep anything else.'
      ]
      scope.introSteps = FALLBACK_STEPS
      // The help page: a big window in the middle of the screen with every part of the game explained, opened
      // with the ? at the top of the HUD or a small ? beside something, which opens it at that section. It closes
      // with its own X or a click outside it, never with Esc, which is the game's own menu key.
      scope.helpState = kept.help
      // help.txt: a line starting with # starts a section (# id | Title, or # id | Title | online), // lines
      // are notes, and every other line is one point.
      scope.readHelp = function (text) {
        var sections = []
        String(text || '').split(/\r?\n/).forEach(function (raw) {
          var line = raw.trim()
          if (!line || line.indexOf('//') === 0) return
          if (line.charAt(0) === '#') {
            var parts = line.slice(1).split('|').map(function (p) { return p.trim() })
            if (parts[0] && parts[1]) sections.push({ id: parts[0], title: parts[1], online: parts[2] === 'online', lines: [] })
            return
          }
          if (sections.length) sections[sections.length - 1].lines.push(line)
        })
        return sections
      }
      var useHelp = function (sections) {
        kept.help.sections = sections
        kept.help.status = sections.length ? 'ready' : 'failed'
        var start = sections.filter(function (s) { return s.id === 'start' })[0]
        scope.introSteps = start && start.lines.length ? start.lines : FALLBACK_STEPS
        var at = kept.help.at
        if (at && !sections.some(function (s) { return s.id === at })) kept.help.at = sections.length ? sections[0].id : 'start'
      }
      var loadHelp = function () {
        if (kept.help.status === 'ready' || kept.help.status === 'loading') return
        if (typeof fetch !== 'function') { kept.help.status = 'failed'; return }
        kept.help.status = 'loading'
        var failed = function () { scope.$evalAsync(function () { kept.help.status = 'failed' }) }
        try {
          fetch(HELP_URL, { cache: 'no-store' })
            .then(function (r) { if (!r || !r.ok || typeof r.text !== 'function') throw new Error('no help'); return r.text() })
            .then(function (text) { scope.$evalAsync(function () { useHelp(scope.readHelp(text)) }) }, failed)
        } catch (e) { failed() }
      }
      // Read when the start page or the help page first opens.
      if (kept.help.status === 'ready') useHelp(kept.help.sections)
      // A point's {names} filled in with the game's own numbers (rules, from rulesView in core.lua).
      scope.helpLine = function (line) {
        var rules = (scope.data && scope.data.rules) || {}
        return scope.unitsText(String(line).replace(/\{(\w+)\}/g, function (all, name) {
          var v = rules[name]
          return typeof v === 'string' || typeof v === 'number' ? String(v) : '...'
        }))
      }
      scope.helpOpen = function () { return !!kept.help.at }
      scope.help = function (id) {
        var sections = kept.help.sections
        var known = sections.some(function (s) { return s.id === id })
        // Before help.txt is read the section asked for is kept, and checked once it is.
        kept.help.at = known || !sections.length ? (id || 'start') : sections[0].id
        kept.help.copied = null
        if (kept.help.status === 'failed') kept.help.status = 'none'
        loadHelp()
        if (!kept.help.seen) {
          kept.help.seen = true
          try { window.localStorage.setItem(HELP_SEEN, '1') } catch (e) {}
        }
      }
      scope.closeHelp = function () { kept.help.at = null; kept.help.copied = null }
      // A click on the dark space around the window closes it; clicks inside the window don't.
      scope.helpBackdrop = function (event) { if (event && event.target === event.currentTarget) scope.closeHelp() }
      scope.helpNext = function () {
        var sections = kept.help.sections
        for (var i = 0; i < sections.length - 1; i++) if (sections[i].id === kept.help.at) { kept.help.at = sections[i + 1].id; return }
      }
      // The live server page and the Discord at the top of the help page: copied for the player to paste into their
      // browser, or opened in it where the game can.
      scope.helpLinks = LINKS
      scope.copyHelpLink = function (which) {
        var url = LINKS[which]
        if (!url) return
        call('setClipboard("' + url + '")')
        kept.help.copied = which
      }
      scope.openHelpLink = function (which) {
        scope.openLink(which)
        kept.help.copied = which
      }
      // While a text box has focus the game's keys are off, so typing does not drive the car.
      var typingNow = false
      scope.typing = function (on) {
        if (typingNow === !!on) return
        typingNow = !!on
        call('if setCEFTyping then setCEFTyping(' + typingNow + ') end')
      }
      // Dot and pay colours: green pays above the usual, red below, gold for a shortage or a jackpot.
      var colors = { high: '#6fcf97', low: '#eb5757', sweet: '#f2c94c' }
      scope.dotColor = function (level) { return colors[level] || '#7d8b88' }
      // Folding sections. One that needs the player (money owed, a puncture, a confirm waiting) is
      // open whatever was chosen, until it is dealt with.
      if (!kept.folds) kept.folds = storedFolds()
      scope.isOpen = function (id, needed) {
        if (needed) return true
        var v = kept.folds[id]
        return typeof v === 'boolean' ? v : !!FOLD_DEFAULTS[id]
      }
      scope.toggle = function (id) { kept.folds[id] = !scope.isOpen(id); storeFolds(kept.folds) }
      // One town job at a time shows its details, load slider and GPS.
      scope.jobOpen = function (id) { return kept.openJob === id }
      scope.toggleJob = function (id) { kept.openJob = kept.openJob === id ? null : id }
      // The filter chips at the top of the Town page: All, Freight (town jobs, fuel runs and power runs together,
      // MadMerick, 7 Dec: "the power and fuel can go with parts, bricks, water"), Dangerous and VIP, each with how many jobs
      // it has. Only kinds with jobs get a chip, and the row only shows when there are two kinds or more. A kind that
      // runs out of jobs falls back to All, so the page is never left empty by a filter.
      if (!kept.kind) kept.kind = storedKind()
      scope.kindChips = [
        { id: 'all', label: 'All', color: '#a7e5c9' }, { id: 'freight', label: 'Freight', color: '#a7e5c9' },
        { id: 'dangerous', label: 'Dangerous', color: '#eb5757' }, { id: 'vip', label: 'VIP', color: '#bb6bd9' }]
      scope.kindCount = function (id, d) {
        d = d || scope.data
        if (!d) return 0
        if (id === 'all') return KINDS.slice(1).reduce(function (n, k) { return n + scope.kindCount(k, d) }, 0)
        var jobs = (d.town && d.town.jobs) || [], n = 0, i
        if (id === 'freight' || id === 'dangerous') {
          for (i = 0; i < jobs.length; i++) if (!!jobs[i].contract === (id === 'dangerous')) n++
          if (id === 'dangerous' && d.beacon && !(scope.boardButton(d) && scope.boardTown(d))) n++
          if (id === 'freight') n += scope.kindCount('fuel', d) + scope.kindCount('power', d)
          return n
        }
        if (d.load) return 0
        // An empty list comes from Lua as {} (an object, with no length), so count only arrays.
        var count = function (list) { return Array.isArray(list) ? list.length : 0 }
        if (id === 'fuel') return count(d.fuelRuns && d.fuelRuns.runs)
        if (id === 'power') return count(d.powerRuns && d.powerRuns.runs)
        var vip = (d.vip && d.vip.jobs) || []
        for (i = 0; i < vip.length; i++) if (!vip[i].done) n++
        return n
      }
      scope.kindShown = function (c, d) { return c.id === 'all' || scope.kindCount(c.id, d) > 0 }
      scope.kindsShown = function (d) {
        var n = 0
        for (var i = 1; i < KINDS.length; i++) if (scope.kindCount(KINDS[i], d) > 0) n++
        return n > 1
      }
      scope.jobKind = function (d) {
        var k = kept.kind
        return k !== 'all' && scope.kindsShown(d) && scope.kindCount(k, d) > 0 ? k : 'all'
      }
      scope.setJobKind = function (id) {
        if (KINDS.indexOf(id) < 0) return
        kept.kind = id; storeKind(id)
      }
      // Whether a kind, or one town job, shows under the chosen chip.
      scope.showKind = function (id) {
        var k = scope.jobKind(scope.data)
        return k === 'all' || k === id || (k === 'freight' && (id === 'fuel' || id === 'power'))
      }
      scope.showJob = function (j) { return scope.showKind(j && j.contract ? 'dangerous' : 'freight') }
      scope.goodNames = function (dots) { return (dots || []).map(function (g) { return g.name }).join(', ') }
      // The fuel gauge's fill: red under a sixth of a tank.
      var gauge = {}
      scope.fuelStyle = function (f) {
        var share = f && f.capacity > 0 ? Math.max(0, Math.min(1, f.litres / f.capacity)) : 0
        gauge.width = Math.round(share * 100) + '%'
        gauge.background = share < 1 / 6 ? '#eb5757' : '#a7e5c9'
        return gauge
      }
      // A short distance: metres (or feet) close by, else as dist() gives it.
      scope.distance = function (metres) {
        if (typeof metres !== 'number' || !isFinite(metres)) return ''
        if (kept.units === 'mi') return metres < 0.1 * METRES_PER_MILE ? Math.round(metres * 3.28084 / 10) * 10 + ' ft' : scope.dist(metres)
        return metres < 1000 ? Math.round(metres) + ' m' : scope.dist(metres)
      }
      var LETTERS = { north: 'N', 'north-east': 'NE', east: 'E', 'south-east': 'SE', south: 'S', 'south-west': 'SW', west: 'W', 'north-west': 'NW' }
      // The job for the minimised strip: where it goes, how far and what it pays. One object is reused,
      // as Angular watches it by reference.
      var trip = {}
      // Close to a business the distance is exact, straight to the spot outside it.
      scope.atShop = function (d) { return !!(d && d.load && ((d.load.business && d.load.business.near) || (d.load.point && d.load.point.near))) }
      scope.trip = function (d) {
        var l = d && d.load
        if (!l) return null
        var started = !l.contract || l.contract.started
        var drop = l.drop && started ? l.drop : null
        var shop = l.business
        trip.to = l.contract ? l.contract.name + (started ? '' : ' start') : (l.drop || l.beacon ? 'off-road drop' : shop ? shop.name + ', ' + l.to : l.to)
        trip.metres = drop ? drop.distanceMetres : scope.atShop(d) ? (shop || l.point).distanceMetres : (started ? l.distanceMetres : null)
        trip.letters = LETTERS[l.direction] || ''
        trip.pay = l.pay
        trip.danger = !!(l.contract || l.beacon)
        return trip
      }
      scope.flashBad = function (d) { return !!(d && d.flash && (d.flash.kind === 'cancelled' || d.flash.kind === 'puncture')) }
      // Every distance on the HUD goes through these, so the km | mi switch changes them all.
      // units(): 'km' or 'mi'. km(metres): the number alone, in the player's unit, to one decimal.
      // dist(metres): '12.3 km' or '7.6 mi'. distKm(km, digits): the same from a number of km, with thousands
      // separated ('1,204 km'), to digits decimals (none unless given). speed(kmh): '80 km/h' or '50 mph'.
      scope.unitChoices = ['km', 'mi']
      scope.units = function () { return kept.units }
      // A few metres: a radius, a range, a height. Metres, or feet on miles.
      scope.short = function (metres) {
        if (typeof metres !== 'number' || !isFinite(metres)) return ''
        return kept.units === 'mi' ? Math.round(metres * 3.28084) + ' ft' : Math.round(metres) + ' m'
      }
      // What each Distance filter button covers, for its tooltip.
      scope.distanceTitle = function (id) {
        return id === 'short' ? 'Up to ' + scope.unitsText('8 km') : id === 'medium' ? scope.unitsText('8 to 13 km')
          : id === 'long' ? scope.unitsText('13 to 300 km') : 'Any distance'
      }
      scope.setUnits = function (v) {
        if (v !== 'km' && v !== 'mi') return
        kept.units = v; storeUnits(v)
        core("setUnits('" + v + "')")
      }
      var inUnits = function (km) { return kept.units === 'mi' ? km * 1000 / METRES_PER_MILE : km }
      scope.km = function (metres) { return typeof metres === 'number' && isFinite(metres) ? inUnits(metres / 1000).toFixed(1) : '' }
      scope.dist = function (metres) { var n = scope.km(metres); return n === '' ? '' : n + ' ' + kept.units }
      scope.distKm = function (km, digits) {
        if (typeof km !== 'number' || !isFinite(km)) return ''
        digits = digits || 0
        return inUnits(km).toLocaleString('en-US', { minimumFractionDigits: digits, maximumFractionDigits: digits }) + ' ' + kept.units
      }
      scope.speed = function (kmh) {
        if (typeof kmh !== 'number' || !isFinite(kmh)) return ''
        return kept.units === 'mi' ? Math.round(kmh * 1000 / METRES_PER_MILE) + ' mph' : Math.round(kmh) + ' km/h'
      }
      // Text with km written into it (the help page's points): each '12 km', '8 to 13 km' or '80 km/h' in miles
      // when the switch is on mi. Prices per km ('$0.50 a km') stay as they are: that is how they are charged.
      scope.unitsText = function (text) {
        text = String(text)
        if (kept.units !== 'mi') return text
        var mi = function (n) {
          var v = inUnits(parseFloat(n.replace(/,/g, '')))
          return v < 10 ? String(Math.round(v * 10) / 10) : Math.round(v).toLocaleString('en-US')
        }
        return text.replace(/(\d[\d,]*(?:\.\d+)?) km\/h/g, function (all, n) { return scope.speed(parseFloat(n.replace(/,/g, ''))) })
          .replace(/(\d[\d,]*(?:\.\d+)?) to (\d[\d,]*(?:\.\d+)?) km\b/g, function (all, a, b) { return mi(a) + ' to ' + mi(b) + ' mi' })
          .replace(/(\d[\d,]*(?:\.\d+)?) km\b/g, function (all, n) { return mi(n) + ' mi' })
          .replace(/(\d[\d,]*) m\b/g, function (all, n) { return scope.short(parseFloat(n.replace(/,/g, ''))) })
      }
      // The one message under the header: what just happened, then what to do. One object is
      // reused, as Angular watches it by reference.
      var notice = { title: '', text: '', color: '#a7e5c9', alert: false }
      scope.notice = function (d) {
        if (!d) return null
        if (d.flash) {
          var bad = d.flash.kind === 'cancelled' || d.flash.kind === 'puncture'
          notice.title = d.flash.title; notice.text = d.flash.text
          notice.color = bad ? '#eb5757' : '#6fcf97'; notice.alert = bad; notice.flash = true
          return notice
        }
        if (!d.stateLabel && !d.sessionStatus) return null
        if (d.state === 'READY' && d.arrived && !d.sessionStatus) return null
        notice.title = d.stateLabel || ''; notice.text = d.sessionStatus; notice.color = '#a7e5c9'; notice.alert = false; notice.flash = false
        return notice
      }
      // The dash's arrow on a job: to the drop-off point or the off-road spot, once there is one to point at.
      scope.dashArrow = function (d) {
        var l = d && d.load
        if (!l) return null
        if (l.point && l.point.near && !l.point.inZone && l.point.arrow != null) return l.point
        if (l.drop && (!l.contract || l.contract.started) && !l.drop.inZone && l.drop.arrow != null) return l.drop
        return null
      }
      // The dash's last line: the one thing waiting for the player, and the tab it's on. One object, reused.
      var dashNote = { title: '', text: '', color: '#f2c94c', tab: 'route', alert: false }
      var note = function (title, text, color, tab, alert) {
        dashNote.title = title; dashNote.text = text; dashNote.color = color; dashNote.tab = tab; dashNote.alert = !!alert
        return dashNote
      }
      scope.dashAlert = function (d) {
        d = d || scope.data
        if (!d) return null
        if (d.insurance) return note('Serious crash.', 'Claim insurance on the Garage page.', '#eb5757', 'garage', true)
        if (d.partsChange || d.carChange) return note('A bill is waiting.', 'Pay or undo it on the Garage page.', '#f2c94c', 'garage')
        if (d.puncture) return note('Puncture.', 'See Repair on the Garage page.', '#eb5757', 'garage', true)
        if (d.repairOwed > 0) return note('Repair owed:', dollars(d.repairOwed) + ' on the Garage page.', '#f2c94c', 'garage')
        if (trailerStuck(d) === 'unhitched') return note('Trailer not hitched.', 'Back up to it to hitch it before you deliver.', '#f2c94c', 'garage', true)
        if (trailerStuck(d) === 'returning') return note('Trailer coming back.', 'Stop on the road and it comes out behind you.', '#f2c94c', 'garage')
        if (lowFuel(d)) return note('Low fuel.', 'Fill up at a petrol station, or press Refuel on the Garage page.', '#eb5757', 'garage', true)
        if (d.tow && d.tow.owed > 0) return note('Tow fee owed:', dollars(d.tow.owed) + ' on the Garage page.', '#f2c94c', 'garage')
        if (d.shipping && d.shipping.booking) return note('Relocation booked.', 'Teleport on the Relocate tab.', '#f2c94c', 'relocate')
        var asks = corpAsks(d)
        if (asks) return note(asks === 1 ? '1 trucker' : asks + ' truckers', 'asking to join your corp, on the Base page.', '#a7e5c9', 'home')
        var s = d.shortages && d.shortages[0]
        if (s) {
          return note('Shortage:', s.town + ' pays \u00d7' + s.pays + ' for ' + String(s.good || '').toLowerCase() + ' \u00b7 ' +
            scope.clock(s.secondsLeft) + (s.distanceMetres > 0 ? ' \u00b7 \u2248 ' + scope.dist(s.distanceMetres) : ''), '#f2c94c', 'route')
        }
        if (d.insuranceDebt && d.insuranceDebt.owed > 0) {
          return note('Insurance debt:', dollars(d.insuranceDebt.owed) + ', paid from your deliveries. Pay it off on the Garage page.', '#f2c94c', 'garage')
        }
        var n = scope.notice(d)
        if (n && !n.flash && n.title) return note(n.title, n.text || '', '#a7e5c9', 'route')
        return null
      }
      // The big button low in the middle of the screen, for the one thing to press now: pick up a beacon, deliver,
      // or run a Time Trial again. (The jobs board opens on the desk.) One object, reused.
      var big = { label: '', sub: '', allowed: false, kind: '' }
      var action = function (label, sub, allowed, kind) {
        big.label = label; big.sub = sub || ''; big.allowed = !!allowed; big.kind = kind
        return big
      }
      scope.bigAction = function (d) {
        d = d || scope.data
        if (!d) return null
        var l = d.load, run = d.trials && d.trials.run
        if (d.beacon && d.beacon.inZone) return action('Pick it up \u00b7 ' + dollars(d.beacon.pay), d.beacon.problem, d.beacon.pickUpAllowed, 'beacon')
        if (l && l.business && l.business.inZone) {
          var shop = l.business.delivery || {}
          return action('Deliver \u00b7 ' + dollars(l.pay), shop.problem || l.business.name, shop.allowed, 'deliver')
        }
        if (l && l.drop && l.drop.inZone && (!l.contract || l.contract.started)) {
          var drop = l.drop.delivery || {}
          return action('Deliver \u00b7 ' + dollars(l.pay), drop.problem, drop.allowed, 'deliver')
        }
        if (d.town && d.town.delivery && d.town.delivery.allowed) return action('Deliver \u00b7 ' + dollars(d.town.delivery.pay), d.town.name, true, 'deliver')
        // (A time trial's Start sits under the ON THE LINE banner at the top of the screen instead.)
        // After a run: go again without opening the HUD.
        if (run && (run.state === 'finished' || run.state === 'cancelled') && run.againAllowed) return action('Run again', run.track, true, 'again')
        return null
      }
      // Time Trials: when every track can't be raced for the same reason, it's said once above them.
      scope.trialsProblem = function (t) {
        var tracks = t && t.tracks
        if (!tracks || !tracks.length || !tracks[0].problem) return ''
        for (var i = 1; i < tracks.length; i++) if (tracks[i].problem !== tracks[0].problem) return ''
        return tracks[0].problem
      }
      scope.runBigAction = function () {
        var b = scope.bigAction(scope.data)
        if (!b || !b.allowed) return
        if (b.kind === 'beacon') scope.pickUpBeacon()
        else if (b.kind === 'deliver') scope.deliverJob()
        else if (b.kind === 'again') scope.trialAgain()
      }
      // True when there is money, spending or mileage that a Save would keep.
      scope.unsaved = function (d) {
        return !!d && (!!d.nameUnsaved || d.unsavedBalance > 0 || d.unsavedSpending > 0 || d.unsavedDistanceKm >= 0.005)
      }
      var plainId = function (id) { return /^[a-z0-9_]+$/.test(String(id)) }
      // The load slider: how much of each job to take, 10% to 100% in steps of 10, by job id. Older
      // AngularJS (as in BeamNG's UI) gives a range input's value as a string, so it is parsed here.
      scope.shares = kept.shares
      scope.shareOf = function (job) {
        var share = job ? parseInt(scope.shares[job.id], 10) : NaN
        return share >= 10 && share <= 100 && share % 10 === 0 ? share : 100
      }
      // What that share comes to, as Lua works it out: whole units (at least one), their kg, and a
      // straight share of the pay in tens of dollars.
      var taken = { units: 0, kg: 0, pay: 0 }
      scope.taken = function (job) {
        if (!job || !(job.units > 0)) { taken.units = 0; taken.kg = 0; taken.pay = 0; return taken }
        var units = Math.max(1, Math.min(job.units, Math.floor(job.units * scope.shareOf(job) / 100 + 0.5)))
        taken.units = units
        taken.kg = units * job.unitKg
        taken.pay = units === job.units ? job.pay : Math.max(10, Math.floor(job.pay * units / job.units / 10 + 0.5) * 10)
        return taken
      }
      // Restore the saved Distance filter once per mount, then follow Lua's board. Reasserting
      // it on every update lets HUD instances with different cached choices fight each other.
      kept.distance = storedDistance(kept.distance)
      var restoreDistance = true
      scope.distances = [{ id: 'any', label: 'Any' }, { id: 'short', label: 'Short' },
        { id: 'medium', label: 'Medium' }, { id: 'long', label: 'Long' }]
      scope.jobDistance = function () { return kept.distance }
      scope.setJobDistance = function (v) {
        if (DISTANCES.indexOf(v) < 0) return
        restoreDistance = false
        kept.distance = v; storeDistance(v)
        core("setJobDistance('" + v + "')")
      }
      var syncDistance = function (data) {
        var distance = data && (data.jobDistance || (data.town && data.town.distance))
        if (DISTANCES.indexOf(distance) < 0) return
        if (restoreDistance && distance !== kept.distance) core("setJobDistance('" + kept.distance + "')")
        restoreDistance = false
        kept.distance = distance
      }
      scope.hasOutside = function (list) { return (list || []).some(function (j) { return !!j.outside }) }
      scope.takeJob = function (job) {
        if (!scope.data.town || scope.data.load || !job || !job.allowed || !plainId(job.id)) return
        core("takeJob('" + job.id + "', " + scope.shareOf(job) + ')')
      }
      // Fuel runs: loaded at the depot on the Fuel runs card, when Lua allows it.
      scope.takeFuelRun = function (run) {
        var f = scope.data.fuelRuns
        if (!f || scope.data.load || !run || !run.allowed || !plainId(run.id)) return
        core("takeFuelRun('" + run.id + "', " + scope.shareOf(run) + ')')
      }
      scope.gpsToRun = function (run) { if (scope.data.gpsAllowed && scope.data.fuelRuns && run && plainId(run.id)) core("gpsToRun('" + run.id + "')") }
      scope.teleportToDepot = function () {
        var f = scope.data.fuelRuns
        if (f && f.teleportAllowed && !f.teleporting) core('teleportToDepot()')
      }
      // Power runs (powerruns.lua): coal loaded at the mine on the Power runs card, when Lua allows it.
      scope.takePowerRun = function (run) {
        var p = scope.data.powerRuns
        if (!p || scope.data.load || !run || !run.allowed || !plainId(run.id)) return
        core("takePowerRun('" + run.id + "', " + scope.shareOf(run) + ')')
      }
      scope.gpsToPowerRun = function (run) { if (scope.data.gpsAllowed && scope.data.powerRuns && run && plainId(run.id)) core("gpsToPowerRun('" + run.id + "')") }
      var sourceId = function (s) { return s && /^[a-z]+$/.test(String(s.id)) }
      scope.gpsToMine = function (s) { if (scope.data.gpsAllowed && scope.data.powerRuns && sourceId(s) && s.name) core("gpsToMine('" + s.id + "')") }
      scope.teleportToMine = function (s) {
        if (scope.data.powerRuns && sourceId(s) && s.name && s.teleportAllowed && !s.teleporting) core("teleportToMine('" + s.id + "')")
      }
      // The sources shown on the card: the ones with a place found, or still being looked for.
      scope.powerSources = function (d) {
        return ((d && d.powerRuns && d.powerRuns.sources) || []).filter(function (s) { return s.name || s.searching })
      }
      // The places on the jobs board's power list: every one but the one the board is at, whose runs it loads.
      scope.otherPowerSources = function (d) {
        var at = scope.boardPower(d) ? d.powerRuns.atSource : null
        return scope.powerSources(d).filter(function (s) { return s.id !== at })
      }
      scope.sourceRuns = function (d, s) {
        return ((d && d.powerRuns && d.powerRuns.runs) || []).filter(function (r) { return r.source === s.id })
      }
      // VIP Race Transit (vipRuns.lua): job ids are whole numbers.
      var vipId = function (j) { return j && typeof j.id === 'number' && isFinite(j.id) && j.id === Math.floor(j.id) && j.id >= 0 }
      scope.vipAtPickup = function (d) {
        var jobs = d && d.vip && d.vip.jobs
        if (!jobs) return false
        for (var i = 0; i < jobs.length; i++) if (jobs[i].atPickup && !jobs[i].done) return true
        return false
      }
      scope.vipTeleport = function (j) { if (vipId(j) && j.teleportAllowed) core('vipTeleport(' + j.id + ')') }
      scope.vipGps = function (j) { if (vipId(j) && scope.data.gpsAllowed) core('vipGps(' + j.id + ')') }
      scope.vipPickUp = function (j) { if (vipId(j) && j.pickUpAllowed) core('vipPickUp(' + j.id + ')') }
      scope.vipGpsDropOff = function () { if (scope.data.gpsAllowed && scope.data.vip && scope.data.vip.run) core('vipGpsDropOff()') }
      scope.vipCancel = function () { if (scope.data.vip && scope.data.vip.run && scope.data.vip.run.cancelAllowed) core('vipCancel()') }
      scope.gpsToDepot = function () { if (scope.data.gpsAllowed && scope.data.fuelRuns && scope.data.fuelRuns.hub) core('gpsToDepot()') }
      scope.deliverJob = function () {
        var d = scope.data
        var town = d.town && d.town.delivery && d.town.delivery.allowed
        var drop = d.load && d.load.drop && d.load.drop.delivery && d.load.drop.delivery.allowed
        var shop = d.load && d.load.business && d.load.business.delivery && d.load.business.delivery.allowed
        if (town || drop || shop) core('deliverJob()')
      }
      // The off-road drop's arrow, turned by how far the spot is off the way the car points.
      var arrow = {}
      scope.arrowStyle = function (drop) {
        var turn = drop && typeof drop.arrow === 'number' && isFinite(drop.arrow) ? Math.round(drop.arrow) : 0
        arrow.transform = 'rotate(' + turn + 'deg)'
        return arrow
      }
      scope.refuel = function () { if (scope.data.refuel && scope.data.refuel.allowed) core('refuel()') }
      scope.abandonJob = function () { if (scope.data.abandonAllowed) core('abandonJob()') }
      scope.recoverRig = function () { if (scope.data.recover && !scope.data.recover.problem) core('recoverRig()') }
      // The special delivery: the EMP at the nearest Raider, one of the run's charges.
      scope.closeRaiderCaught = function () { if (scope.data.raiderCaught) core('closeRaiderCaught()') }
      scope.closeDesertDone = function () { if (scope.data.desertDone) core('closeDesertDone()') }
      scope.empRaider = function () { if (scope.data.desert && scope.data.desert.emp) core('empHotkey()') }
      // Heli flights: hire asks Lua to confirm, and so does Back to my car.
      scope.hireHeli = function () { if (scope.data.heli && scope.data.heli.hireAllowed) core('hireHeli()') }
      scope.backToCar = function () {
        var hired = scope.data.heli && scope.data.heli.hired
        if (hired && hired.backAllowed) core('backToCar()')
      }
      // The mod's page: opened in the browser where the game can, and copied in case it can't.
      scope.openHeliMod = function () {
        var page = scope.data.heli && scope.data.heli.modPage
        if (typeof page === 'string' && /^https:\/\/[A-Za-z0-9./_-]+$/.test(page)) {
          call('if openWebBrowser then openWebBrowser("' + page + '") end setClipboard("' + page + '")')
        }
      }
      // A "don't ask questions" beacon: picked up at its spot in the car, or ignored (asked twice).
      scope.pickUpBeacon = function () { if (scope.data.beacon && scope.data.beacon.pickUpAllowed) core('pickUpBeacon()') }
      scope.ignoreBeacon = function () { if (scope.data.beacon) core('ignoreBeacon()') }
      scope.claimInsurance = function () { if (scope.data.insurance && scope.data.insurance.allowed) core('claimInsurance()') }
      // GPS on the Nearby list: the route to the middle of that town.
      scope.gpsToContract = function (contract) { if (scope.data.gpsAllowed && plainId(contract)) core("gpsToContract('" + contract + "')") }
      scope.gpsToTown = function (place) { if (scope.data.gpsAllowed && plainId(place)) core("gpsToTown('" + place + "')") }
      scope.gpsToFreight = function (place, depot) {
        if (scope.data.gpsAllowed && plainId(place) && (depot == null || plainId(depot))) {
          core("gpsToFreight('" + place + "'" + (depot == null ? '' : ",'" + depot + "'") + ")")
        }
      }
      scope.gpsToFreightCatalog = function (key) {
        if (scope.data.gpsAllowed && plainId(key)) core("gpsToFreightCatalog('" + key + "')")
      }
      scope.gpsToFreightJob = function (job) { if (scope.data.gpsAllowed && plainId(job)) core("gpsToFreightJob('" + job + "')") }
      scope.gpsToFreightDrop = function (job) { if (scope.data.gpsAllowed && plainId(job)) core("gpsToFreightDrop('" + job + "')") }
      scope.bookShipping = function (destination) {
        if (scope.data.shipping && !scope.data.shipping.booking && plainId(destination)) core("bookShipping('" + destination + "')")
      }
      // Relocating anywhere else: the big map (BeamNG.Earth's, on its level) opens, the player right-clicks a spot and
      // presses Teleport here, and a pop-up asks them to pay for it, or to go back for free.
      scope.openBigMap = function () {
        if (scope.data.shipping && scope.data.shipping.mapAllowed) openBigMap()
      }
      scope.payRelocation = function () { if (scope.data.relocateHere && scope.data.relocateHere.payAllowed) core('payRelocation()') }
      scope.goBackUnpaid = function () { if (scope.data.relocateHere && scope.data.relocateHere.backAllowed) core('goBackUnpaid()') }
      scope.goBackToCar = function () { if (scope.data.footAway && scope.data.footAway.backAllowed) core('goBackToCar()') }
      // The backup to the big map: coordinates pasted on the Relocate tab, teleported to or copied.
      scope.ship = kept.ship
      scope.parseCoordinates = function (text) {
        var m = /^\s*(-?\d+(?:\.\d+)?)\s*[, ]\s*(-?\d+(?:\.\d+)?)\s*$/.exec(String(text || ''))
        if (!m) return null
        var lat = parseFloat(m[1]), lon = parseFloat(m[2])
        if (!(lat >= -90 && lat <= 90 && lon >= -180 && lon <= 180)) return null
        return { latitude: lat, longitude: lon }
      }
      scope.relocateTo = function () {
        var p = scope.parseCoordinates(scope.ship.coords)
        scope.ship.error = p ? null : 'Paste latitude, longitude, like -16.19, -67.73.'
        if (p && scope.data.shipping && scope.data.shipping.mapAllowed) core('relocateTo(' + p.latitude + ', ' + p.longitude + ')')
      }
      scope.copyPasted = function () {
        var p = scope.parseCoordinates(scope.ship.coords)
        scope.ship.error = p ? null : 'Paste latitude, longitude, like -16.19, -67.73.'
        if (p) scope.copyCoordinates(p)
      }
      scope.bookOffer = function () { if (scope.data.shipping && scope.data.shipping.offer && scope.data.shipping.offer.allowed) core('bookOffer()') }
      scope.clock = function (seconds) {
        if (typeof seconds !== 'number' || !isFinite(seconds)) return ''
        var s = Math.max(0, Math.ceil(seconds))
        return Math.floor(s / 60) + ':' + ('0' + (s % 60)).slice(-2)
      }
      // Mayday Rescue: a free teleport to an edge of the circle ('n', 'e', 's' or 'w'), when Lua allows it.
      scope.maydayEdge = function (edge) {
        var m = scope.data && scope.data.mayday
        if (!m || !edge || !edge.allowed || ['n', 'e', 's', 'w'].indexOf(edge.id) < 0) return
        core('maydayEdge("' + edge.id + '")')
      }
      // Time Trials: the race car's tyres, racing a track, and the run's buttons, when Lua allows them.
      scope.setRaceTyres = function (t) {
        var car = scope.data.trials && scope.data.trials.car
        if (car && car.tyresAllowed && t && (t.id === 'road' || t.id === 'rally')) core('setRaceTyres("' + t.id + '")')
      }
      // The ghost to race: Off, your best, or this week's fastest (a ball on the road, and the live gap to it).
      scope.ghostChoices = [{ id: 'off', name: 'Off' }, { id: 'mine', name: 'My best' }, { id: 'week', name: 'Week\'s best' }]
      scope.trialGhost = function (id) {
        var g = scope.data.trials && scope.data.trials.run && scope.data.trials.run.ghost
        if (g && g.changeAllowed && ['off', 'mine', 'week'].indexOf(id) >= 0) core('trialGhost("' + id + '")')
      }
      scope.ghostNote = function (g) {
        if (!g) return ''
        if (g.choice === 'mine') return g.mine ? 'Your best, ' + scope.lapTime(g.mineTime) : 'No run of yours here yet: finish one clean.'
        if (g.choice === 'week') {
          if (!g.week) return 'Nobody has a time this week yet.'
          return (g.racing === 'week' ? '' : 'Loading ') + (g.weekName || 'The leader') + ', ' + scope.lapTime(g.weekTime)
        }
        return 'Gap at each gate to your best.'
      }
      scope.vsLabel = function (run) {
        var g = run && run.ghost
        if (g && g.racing === 'week') return 'VS ' + String(g.name || 'WEEK\'S BEST').toUpperCase()
        return 'VS BEST'
      }
      // The pit prep screen: this week's row for the track at the start, and the game's own tuning menu (free).
      scope.raceStartTrack = function () {
        var t = scope.data.trials, run = t && t.run
        if (!run || !t.tracks) return null
        for (var i = 0; i < t.tracks.length; i++) if (t.tracks[i].id === run.id) return t.tracks[i]
        return null
      }
      scope.tuneRaceCar = function () {
        var t = scope.data.trials, run = t && t.run
        if (!run || !t.inCar || run.state !== 'approach' || run.stage !== 'ready') return
        core('tuneRaceCarOpening()')
        showTunePanel()
        call("if guihooks then guihooks.trigger('ChangeState', {state = 'menu.vehicleconfig.tuning'}) end")
      }
      // Go to the line closes the pit prep screen; Pit prep on the run card opens it again at the start.
      scope.trialPits = function (open) {
        var run = trialRun()
        if (!run) return
        if (open && run.pitsAllowed) core('trialPits(true)')
        else if (!open && run.pickTyres) core('trialPits(false)')
      }
      scope.raceTrack = function (track) {
        if (track && track.raceAllowed && /^[a-z0-9_]+$/.test(track.id)) core('raceTrack("' + track.id + '")')
      }
      // The race look on screen during a run: GO! when the lights go green, a pop when the gap to the best changes at a
      // checkpoint (the gap itself stays on), and the finish banner for a few seconds. Timed from when each state arrives.
      scope.raceFx = kept.raceFx = kept.raceFx || { show: true, now: 0 }
      var syncRace = function (data) {
        var run = data && data.trials && data.trials.run
        var fx = scope.raceFx
        var now = Date.now()
        var state = run ? run.state : null
        if (state === 'running' && fx.state === 'staged') {
          fx.goUntil = now + 1500
          playRaceSound(GO_SOUND, 0.9)
        }
        // A beep as each light comes on: the countdown's 3, 2 and 1.
        var count = state === 'staged' && run.countdown ? run.countdown : null
        if (count && count !== fx.countdown) playRaceSound(LIGHT_SOUND, 0.8)
        fx.countdown = count
        if (state === 'running' && fx.state === 'running' && run.next !== fx.next) fx.deltaUntil = now + 400
        if (state === 'finished' && fx.state !== 'finished') {
          fx.finishUntil = now + 8000
          var result = run.result
          if (result && typeof result.delta === 'number' && result.delta > 0) playRaceSound(SLOWER_SOUND, 0.9)
          if (result && ((typeof result.delta === 'number' && result.delta < 0) || result.first)) playRaceSound(NEW_BEST_SOUND, 0.9)
        }
        fx.state = state
        fx.next = run ? run.next : null
        fx.now = now
      }
      // Player tracks: a review run on one, and its stars once Lua says the player can rate it.
      scope.reviewTrack = function (t) {
        if (t && t.raceAllowed && /^c[0-9]+$/.test(t.id)) core('reviewTrack("' + t.id + '")')
      }
      scope.rateTrack = function (t, n) {
        if (t && t.canRate && /^c[0-9]+$/.test(t.id) && [1, 2, 3, 4, 5].indexOf(n) >= 0) core('rateTrack("' + t.id + '", ' + n + ')')
      }
      // Make a track (trialBuilder.lua): Lua checks every press again.
      scope.build = kept.build = kept.build || { name: '' }
      var builder = function () { return scope.data && scope.data.trials && scope.data.trials.builder }
      var gateNo = function (i) { return typeof i === 'number' && i >= 1 && i <= 99 && Math.floor(i) === i }
      scope.cleanTrackName = function (text) {
        var name = String(text == null ? '' : text).replace(/[^A-Za-z0-9 .,'!()\-\u00C0-\u024F]/g, '').replace(/\s+/g, ' ').trim()
        return Array.from(name).slice(0, 40).join('').trim()
      }
      scope.builderStart = function (kind) {
        var b = builder()
        if (b && !b.open && b.allowed) core('builderStart("' + (kind === 'circuit' ? 'circuit' : 'sprint') + '")')
      }
      scope.builderDo = function (what) {
        var b = builder()
        if (!b || !b.open || ['builderDrop', 'builderMoveHere', 'builderUndo', 'builderTest', 'builderBack', 'builderSend', 'builderQuit'].indexOf(what) < 0) return
        core(what + '()')
      }
      scope.builderType = function (kind) {
        var b = builder()
        if (b && b.open && (kind === 'sprint' || kind === 'circuit')) core('builderType("' + kind + '")')
      }
      // A circuit's laps: one more or one fewer, 1 to the most the game allows.
      scope.builderLaps = function (step) {
        var b = builder()
        if (!b || !b.open || b.type !== 'circuit') return
        var n = (b.laps || 1) + step
        if (n >= 1 && n <= (b.maxLaps || 10)) core('builderLaps(' + n + ')')
      }
      scope.builderName = function () {
        var b = builder(), name = scope.cleanTrackName(scope.build.name)
        scope.build.name = name
        if (b && b.open && name) core('builderName("' + name + '")')
      }
      scope.builderSelect = function (i) {
        var b = builder()
        if (!b || !b.open) return
        if (i === null || b.picked === i) return core('builderSelect(nil)')
        if (gateNo(i)) core('builderSelect(' + i + ')')
      }
      scope.builderDelete = function (i) { var b = builder(); if (b && b.open && gateNo(i)) core('builderDelete(' + i + ')') }
      scope.builderReorder = function (i, by) { var b = builder(); if (b && b.open && gateNo(i) && (by === 1 || by === -1)) core('builderReorder(' + i + ', ' + by + ')') }
      scope.builderWidth = function (g, by) {
        var b = builder()
        if (b && b.open && g && gateNo(g.index) && (by === 2 || by === -2)) core('builderWidth(' + g.index + ', ' + (g.width + by) + ')')
      }
      // The admin card: Lua only shows it to the server's admins, and the server checks again.
      var trialAdmin = function () { return scope.data && scope.data.trials && scope.data.trials.admin }
      scope.adminNext = kept.adminNext = kept.adminNext || { ids: [], touched: false }
      var trackIdOk = function (v) { return typeof v === 'string' && /^[a-z0-9_]{1,24}$/.test(v) }
      scope.trialPool = function (action, t) {
        if (!trialAdmin() || ['add', 'drop', 'delete', 'auto', 'on', 'off'].indexOf(action) < 0) return
        if (action === 'auto') { scope.adminNext.touched = false; return core('trialPool("auto")') }
        if (t && trackIdOk(t.id)) core('trialPool("' + action + '", "' + t.id + '")')
      }
      // Next week on a track row picks it for next week, up to three; pressed again, it's unpicked.
      scope.adminPicked = function (t) { return !!t && scope.adminNext.ids.indexOf(t.id) >= 0 }
      scope.adminPick = function (t) {
        if (!t || !trackIdOk(t.id)) return
        var ids = scope.adminNext.ids
        var at = ids.indexOf(t.id)
        if (!scope.adminNext.touched) ids = []
        else ids = ids.slice()
        if (at >= 0 && scope.adminNext.touched) ids.splice(at, 1)
        else if (ids.length < 3) ids.push(t.id)
        scope.adminNext.ids = ids
        scope.adminNext.touched = true
      }
      scope.trialNext = function () {
        var ids = scope.adminNext.ids.slice(0, 3)
        if (!trialAdmin() || ids.length !== 3 || !ids.every(trackIdOk)) return
        scope.adminNext.touched = false
        core('trialNext("' + ids.join('", "') + '")')
      }
      // The three boxes show next week's tracks until the admin changes one.
      var syncAdmin = function (data) {
        var a = data && data.trials && data.trials.admin
        if (a && a.next && !scope.adminNext.touched) scope.adminNext.ids = a.next.tracks.map(function (t) { return t.id })
      }
      var trialRun = function () { return scope.data.trials && scope.data.trials.run }
      scope.trialStart = function () { var r = trialRun(); if (r && r.startAllowed) core('trialStart()') }
      scope.trialAbort = function () { var r = trialRun(); if (r && r.stopAllowed) core('trialAbort()') }
      scope.trialAgain = function () { var r = trialRun(); if (r && r.againAllowed) core('trialAgain()') }
      scope.trialRepair = function () { var r = trialRun(); if (r && r.repairAllowed) core('trialRepair()') }
      scope.trialBack = function () { if (scope.data.trials && scope.data.trials.inCar) core('trialBack()') }
      // A run's time: 1:12.408, or 48.020 under a minute.
      scope.lapTime = function (seconds) {
        if (typeof seconds !== 'number' || !isFinite(seconds) || seconds < 0) return '--'
        var ms = Math.round(seconds * 1000)
        var m = Math.floor(ms / 60000), s = Math.floor(ms / 1000) % 60, f = ('00' + (ms % 1000)).slice(-3)
        return m > 0 ? m + ':' + ('0' + s).slice(-2) + '.' + f : s + '.' + f
      }
      // How long until the week's tracks change: 3 days 4 h, or 5 h 12 min.
      scope.weekLeft = function (seconds) {
        if (typeof seconds !== 'number' || !isFinite(seconds) || seconds < 0) return ''
        var d = Math.floor(seconds / 86400), h = Math.floor(seconds % 86400 / 3600), m = Math.floor(seconds % 3600 / 60)
        if (d > 0) return d + (d === 1 ? ' day ' : ' days ') + h + ' h'
        return h > 0 ? h + ' h ' + m + ' min' : m + ' min'
      }
      // The "While you were away" card on a server: Got it closes it.
      scope.dismissAway = function () { core('dismissAway()') }
      // 1st, 2nd, 3rd, 4th, 11th, 21st: a place on the leaderboard.
      scope.ordinal = function (n) {
        n = Math.floor(Number(n))
        if (!isFinite(n) || n < 1) return ''
        var t = n % 100, u = n % 10
        return n + (t >= 11 && t <= 13 ? 'th' : u === 1 ? 'st' : u === 2 ? 'nd' : u === 3 ? 'rd' : 'th')
      }
      // A long wait as days and hours, or hours and minutes: 2d 14h, 5h 12m.
      scope.until = function (seconds) {
        if (typeof seconds !== 'number' || !isFinite(seconds)) return ''
        var m = Math.max(0, Math.floor(seconds / 60))
        var d = Math.floor(m / 1440), h = Math.floor((m % 1440) / 60)
        return d > 0 ? d + 'd ' + h + 'h' : h + 'h ' + (m % 60) + 'm'
      }
      // Relocate to a player: by the server's number for them, and whether others may relocate to this player.
      scope.findPlayer = function (p) {
        var id = p ? Number(p.id) : NaN
        if (scope.data.shipping && scope.data.shipping.players && p.allowed && Number.isInteger(id) && id >= 0) core('findPlayer(' + id + ')')
      }
      scope.setFindable = function (on) {
        if (scope.data.shipping && scope.data.shipping.players) core('setFindable(' + (on ? 'true' : 'false') + ')')
      }

      scope.cancelShipping = function () { if (scope.data.shipping && scope.data.shipping.booking) core('cancelShipping()') }
      scope.save = function () { if (scope.data.saveAllowed) core('save()') }
      // Opens Google Street View of where the truck is in the player's web browser.
      scope.openStreetView = function () { if (scope.data.streetView) core('openStreetView()') }
      // Sightseeing: saves, swaps the truck for the free Moonhawk; Return to your job brings it back.
      scope.goSightseeing = function () { if (scope.data.sightseeing && scope.data.sightseeing.allowed) core('goSightseeing()') }
      scope.returnToJob = function () { if (scope.data.sightseeing && scope.data.sightseeing.returnAllowed) core('returnToJob()') }
      // Opens the Base map (circles, borders and the truck, from the same little web server) in the browser.
      scope.openBaseMap = function () { if (scope.data.baseMap) core('openBaseMap()') }
      scope.openNavigation = function () { if (scope.data.navigation) core('openNavigation()') }
      scope.openTrackMaker = function () { core('openTrackMaker()') }
      scope.openRadio = function () { if (scope.data.radio) core('openRadio()') }
      scope.stopStreetView = function () { if (scope.data.streetView && scope.data.streetView.on) core('stopStreetView()') }
      scope.requestRepairQuote = function () { if (scope.data.repairQuoteAllowed) core('requestRepairQuote()') }
      scope.repairVehicle = function () { if (scope.data.repairAllowed) core('repairVehicle()') }
      scope.towHere = function () { if (scope.data.tow && scope.data.tow.allowed) core('towHere()') }
      scope.payTow = function () { if (scope.data.tow && scope.data.tow.payAllowed) core('payTow()') }
      scope.payInsurance = function () { if (scope.data.insuranceDebt && scope.data.insuranceDebt.payAllowed) core('payInsurance()') }
      scope.getOut = function () { if (scope.data.tow && scope.data.tow.getOutAllowed) core('getOut()') }
      // Paying for a bill takes two presses: the first asks to confirm that total, and a changed
      // total asks again.
      scope.confirming = { kind: null, cost: null }
      scope.askToPay = function (kind, cost) { scope.confirming.kind = kind; scope.confirming.cost = cost }
      scope.isConfirming = function (kind, cost) { return scope.confirming.kind === kind && scope.confirming.cost === cost }
      scope.cancelPay = function () { scope.confirming.kind = null; scope.confirming.cost = null }
      scope.buyParts = function () { if (scope.data.buyPartsAllowed) core('buyParts()') }
      scope.revertParts = function () { if (scope.data.revertPartsAllowed) core('revertParts()') }
      scope.buyTrailerParts = function () { if (scope.data.trailerPartsChange && scope.data.trailerPartsChange.payAllowed) core('buyTrailerParts()') }
      scope.revertTrailerParts = function () { if (scope.data.trailerPartsChange) core('revertTrailerParts()') }
      scope.buyCar = function () { if (scope.data.buyCarAllowed) core('buyCar(false)') }
      // Keep: the old car is parked in a free slot of Your cars instead of being traded in.
      scope.keepCar = function () { if (scope.data.keepCarAllowed) core('buyCar(true)') }
      // Home: Buy this spot asks to confirm on the HUD first.
      scope.depotSelection = {}
      scope.depotLayout = function () {
        var d = scope.data.home && scope.data.home.physical
        if (!d) return
        var selected = scope.depotSelection.id || d.defaultLayout
        return (d.layouts || []).find(function (layout) { return layout.id === selected })
      }
      scope.selectDepotLayout = function (id) {
        var d = scope.data.home && scope.data.home.physical
        if (!d || d.preview && d.preview.clearing || !(d.layouts || []).some(function (layout) { return layout.id === id })) return
        scope.depotSelection.id = id
        if (d.preview) scope.depotCommand('layout')
      }
      scope.depotCommand = function (action) {
        var physical = scope.data.home && scope.data.home.physical
        if (!physical || (action === 'start' && !physical.canStart)) return
        if (action === 'confirm' && !(physical.preview && physical.preview.canConfirm)) return
        if (action === 'start' || action === 'layout') {
          var layout = scope.depotLayout()
          if (layout && /^[a-z]+$/.test(layout.id)) core("depotCommand('" + action + ":" + layout.id + "')")
          return
        }
        if (/^(confirm|cancel|fix|resume|nearer|farther|forward|back|left|right|turnLeft|turnRight|turnLeftLarge|turnRightLarge)$/.test(action)) {
          core("depotCommand('" + action + "')")
        }
      }
      scope.claimHome = function () { if (scope.data.home && scope.data.home.claimAllowed) core('claimHome()') }
      // Your cars: car is a parked car from data.fleet.parked; its index is its place in the list, from 1. Drive needs no
      // confirm (the fee shows on the button); Sell asks to confirm first.
      var parked = function (car) { return car && Number.isInteger(car.index) && car.index >= 1 && car.index <= 9 }
      scope.guideDepotSwitch = function () { if (scope.data.fleet && scope.data.fleet.guideBay) core('guideDepotSwitch()') }
      scope.parkDepotVehicle = function (car) {
        if (parked(car) && car.driveAllowed && scope.data.fleet && scope.data.fleet.parkReady) core('parkDepotVehicle(' + car.index + ')')
      }
      scope.cancelHomeRig = function () { if (scope.data.depotRigCancel && !scope.data.depotRigCancel.reason) core('cancelHomeRig()') }
      scope.retryHomeRig = function () { if (scope.data.depotRigRetry) core('retryHomeRig()') }
      scope.parkDepotTrailer = function () { if (scope.data.trailer && scope.data.trailer.physicalPark) core('parkDepotTrailer()') }
      scope.swapCars = function (car) { if (parked(car) && car.driveAllowed) core('swapCars(' + car.index + ')') }
      scope.buyCarSlot = function () { if (scope.data.fleet && scope.data.fleet.buySlot && scope.data.fleet.buySlot.allowed) core('buyCarSlot()') }
      scope.sellParkedCar = function (car) { if (parked(car) && car.sellAllowed) core('sellParkedCar(' + car.index + ')') }
      // The empty slots' numbers, after the car being driven and the parked ones.
      scope.fleetEmpty = function (f) {
        var out = []
        if (!f) return out
        for (var n = f.used + 1; n <= f.slots; n++) out.push(n)
        return out
      }
      // Corps: base and who are numbers from the server.
      var num = function (n) { n = Number(n); return isFinite(n) && n > 0 ? String(Math.floor(n)) : null }
      scope.askToJoin = function (id) { if (num(id)) core('askToJoin(' + num(id) + ')') }
      scope.cancelJoin = function () { core('cancelJoin()') }
      scope.leaveCorp = function () { core('leaveCorp()') }
      scope.cancelLeaveCorp = function () { core('cancelLeaveCorp()') }
      scope.corpAccept = function (id) { if (num(id)) core('corpAccept(' + num(id) + ')') }
      scope.corpRefuse = function (id) { if (num(id)) core('corpRefuse(' + num(id) + ')') }
      scope.corpRemove = function (id) { if (num(id)) core('corpRemove(' + num(id) + ')') }
      // The land race: Open a base here, and how full the land bar is (the winning share is the end of the bar).
      scope.openBase = function () { var c = scope.data.home && scope.data.home.conquest; if (c && c.openAllowed) core('openBase()') }
      scope.landBar = function (c) {
        var win = c && c.race && Number(c.race.win) > 0 ? Number(c.race.win) : 100
        var land = c ? Number(c.land) || 0 : 0
        return Math.max(0, Math.min(100, land / win * 100))
      }
      scope.removing = null
      scope.setRemoving = function (id) { scope.removing = id }
      scope.revertCar = function () { if (scope.data.revertCarAllowed) core('revertCar()') }
      // Buy second hand: opens or closes the town's list; a car is picked by its place in it.
      scope.openUsedCars = function (open) { core('openUsedCars(' + (open ? 'true' : 'false') + ')') }
      scope.buyUsedCar = function (offer) {
        if (offer && offer.allowed && [1, 2, 3, 4, 5, 6, 7, 8, 9].indexOf(offer.slot) >= 0) core('buyUsedCar(' + offer.slot + ')')
      }
      // Trailer: one picked in the game's vehicle menu comes out with a bill, bought or undone here.
      scope.buyPickedTrailer = function () { if (scope.data.trailer && scope.data.trailer.bill && scope.data.trailer.bill.payAllowed) core('buyPickedTrailer()') }
      scope.undoPickedTrailer = function () { if (scope.data.trailer && scope.data.trailer.bill) core('undoPickedTrailer()') }
      // Road trains: a parked trailer or dolly goes behind the rig, or one in the rig is parked, by its place on its list.
      scope.addToRig = function (spare, delivery) {
        if (spare && (delivery ? spare.rigDeliveryAllowed : spare.rigAllowed) && Number.isInteger(spare.index) && spare.index >= 1 && spare.index <= 99) {
          core('addToRig(' + spare.index + (delivery ? ', true)' : ')'))
        }
      }
      scope.parkFromRig = function (row) {
        if (row && row.parkAllowed && Number.isInteger(row.index) && row.index >= 1 && row.index <= 9) core('parkFromRig(' + row.index + ')')
      }
      scope.buyTrailerSlot = function () {
        if (scope.data.trailer && scope.data.trailer.slots && scope.data.trailer.slots.buyAllowed) core('buyTrailerSlot()')
      }
      // Park at base / Send to base ('base') or Store at depot ('depot'); a confirm after the load warning sends the same place.
      scope.storeTrailer = function (place) {
        var t = scope.data.trailer
        if (!t || (place !== 'base' && place !== 'depot')) return
        var allowed = place === 'base' ? (t.parkAllowed || t.sendAllowed) : t.depotAllowed
        if (allowed || t.storeArmed === place) core("storeTrailer('" + place + "')")
      }
      // Your trailers: each parked trailer's row, by its place on the list (from 1).
      var spareRow = function (row) { return row && Number.isInteger(row.index) && row.index >= 1 && row.index <= 9 }
      scope.swapTrailers = function (row) { if (spareRow(row) && (row.swapAllowed || row.swapArmed)) core('swapTrailers(' + row.index + ')') }
      scope.hitchSpareTrailer = function (row, delivery) {
        if (spareRow(row) && (delivery ? row.deliveryAllowed : row.hitchAllowed)) {
          core('hitchSpareTrailer(' + row.index + (delivery ? ', true)' : ')'))
        }
      }
      scope.sellSpareTrailer = function (row) { if (spareRow(row)) core('sellSpareTrailer(' + row.index + ')') }
      scope.cancelStoreTrailer = function () { if (scope.data.trailer && scope.data.trailer.storeArmed) core('cancelStoreTrailer()') }
      scope.bringOutTrailer = function (delivery) {
        var trailer = scope.data.trailer
        if (trailer && (delivery ? trailer.deliveryAllowed : trailer.bringOutAllowed)) {
          core(delivery ? 'bringOutTrailer(true)' : 'bringOutTrailer()')
        }
      }
      scope.sellTrailer = function () { if (scope.data.trailer && scope.data.trailer.sellAllowed) core('sellTrailer()') }
      scope.repairTrailer = function () { if (scope.data.trailer && scope.data.trailer.repairAllowed) core('repairTrailer()') }
      // Open the game's own parts menu (Ctrl+W) and car selector (Ctrl+E); the bill then shows up on the Garage tab.
      scope.openPartsMenu = function () {
        if (scope.data.garageLocked) return
        // Lua notes the camera first, so it can put the player back on it when the menu closes.
        core('partsMenuOpening()')
        call("if core_vehicles and core_vehicles.openPartsSelectorUI then core_vehicles.openPartsSelectorUI() " +
          "elseif guihooks then guihooks.trigger('ChangeState', {state = 'menu.vehicleconfig.parts'}) end")
      }
      // Runs the game's own Ctrl+E action: changing the UI state to the old menu.vehicles route hides
      // the whole UI in this game version instead of opening the car selector.
      scope.openCarMenu = function () {
        if (scope.data.garageLocked) return
        // Lua turns the menu's Spawn new into Replace first, so either button ends on the Garage tab's bill.
        core('carMenuOpening()')
        call("if core_input_actions and core_input_actions.triggerDownUp then core_input_actions.triggerDownUp('vehicle_selector') end")
      }
      // The first press asks Lua to confirm; the second wipes the save.
      scope.newGame = function () { if (scope.data.newGameAllowed) core('newGame()') }
      scope.cancelNewGame = function () { if (scope.data && scope.data.newGameArmed) core('cancelNewGame()') }
      scope.coordinates = function (position) {
        if (!position || typeof position.latitude !== 'number' || typeof position.longitude !== 'number' ||
            !isFinite(position.latitude) || !isFinite(position.longitude) ||
            Math.abs(position.latitude) > 90 || Math.abs(position.longitude) > 180) return ''
        return position.latitude.toFixed(8) + ', ' + position.longitude.toFixed(8)
      }
      // The mod asks BeamNG.Earth to teleport the player to the last save (or the start town).
      // Start here: a new game starts wherever the player is. The start page closes, keeping the name.
      scope.startHere = function () {
        if (!scope.data || !scope.data.startHereAllowed) return
        if (scope.intro.open) scope.closeIntro()
        core('startHere()')
      }
      // From the start page, the page closes so the player sees the world load.
      scope.teleportToResume = function () {
        if (!scope.data || !scope.data.teleportAllowed) return
        if (scope.intro.open) scope.closeIntro()
        core('teleportToResume()')
      }
      // ...and to the start of a dangerous contract just taken.
      scope.teleportToContract = function () {
        var load = scope.data && scope.data.load
        if (load && load.contract && load.contract.teleportAllowed) core('teleportToContract()')
      }
      scope.teleportToBooking = function () {
        var booking = scope.data && scope.data.shipping && scope.data.shipping.booking
        if (booking && booking.teleportAllowed) core('teleportToBooking()')
      }
      scope.copyCoordinates = function (position) {
        var text = scope.coordinates(position)
        if (text) call('setClipboard("' + text + '")')
      }
      // The Street View address, for when the browser did not open by itself.
      scope.copyStreetView = function () {
        var url = scope.data && scope.data.streetView && scope.data.streetView.url
        if (typeof url === 'string' && /^http:\/\/127\.0\.0\.1:\d+\/$/.test(url)) call('setClipboard("' + url + '")')
      }
      scope.copyBaseMap = function () {
        var url = scope.data && scope.data.baseMap && scope.data.baseMap.url
        if (typeof url === 'string' && /^http:\/\/127\.0\.0\.1:\d+\/bases$/.test(url)) call('setClipboard("' + url + '")')
      }
      scope.copyNavigation = function () {
        var url = scope.data && scope.data.navigation && scope.data.navigation.url
        if (typeof url === 'string' && /^http:\/\/127\.0\.0\.1:\d+\/window\/stickman_gps$/.test(url)) call('setClipboard("' + url + '")')
      }
      scope.copyTrackMaker = function () {
        var b = scope.data && scope.data.trials && scope.data.trials.builder
        var url = b && b.mapUrl
        if (typeof url === 'string' && /^http:\/\/127\.0\.0\.1:\d+\/track-maker$/.test(url)) call('setClipboard("' + url + '")')
      }
      scope.copyRadio = function () {
        var url = scope.data && scope.data.radio && scope.data.radio.url
        if (typeof url === 'string' && /^http:\/\/127\.0\.0\.1:\d+\/radio$/.test(url)) call('setClipboard("' + url + '")')
      }
      // The Copy link button under the HUD's title: copies MadMerick's Ko-fi page for the player to paste
      // into their browser. It doesn't open the browser, so the game stays in front.
      scope.copySupport = function () {
        call('setClipboard("' + KOFI + '")')
        scope.hud.supportCopied = true
      }
      // The Ko-fi link on the start page: opened in the browser where the game can, and copied in case it can't.
      // The Land Race and Leaderboard tab: the live server page's address, copied for the player to open on their
      // phone or PC and follow the race out of the game. Copying only, so nothing opens over the game.
      scope.liveAddress = LINKS.server
      scope.copyLiveAddress = function () {
        call('setClipboard("' + LINKS.server + '")')
        scope.intro.liveCopied = true
      }
      scope.raceDays = function (n) { return n === 1 ? '1 day left' : n + ' days left' }
      // The leaderboard's line when folded: the player's place, how far behind the leader, or who leads.
      scope.boardSummary = function (st) {
        var board = (st && st.board) || []
        if (!board.length) return st && st.waiting ? 'waiting for the server' : 'nobody yet'
        var mine = st.me || board.filter(function (r) { return r.mine })[0]
        var top = board[0]
        if (mine && mine.rank === 1) return "you're 1st"
        if (mine) return "you're " + scope.ordinal(mine.rank) + ', $' + (top.wealth - mine.wealth).toLocaleString('en-US') + ' behind ' + top.name
        return top.name + ' leads, $' + top.wealth.toLocaleString('en-US')
      }
      scope.raceSummary = function (st) {
        var r = st && st.race
        if (!r || !r.leader) return 'nobody holds land yet'
        return r.leader + ' leads with ' + r.leaderLand + '% of ' + r.win + '%'
      }
      // A land bar's width: the share against what wins, so the bar fills at the win.
      scope.landWidth = function (land, win) { return Math.max(1, Math.min(100, win > 0 ? land / win * 100 : 0)) + '%' }
      scope.openKofi = function () {
        call('if openWebBrowser then openWebBrowser("' + KOFI + '") end setClipboard("' + KOFI + '")')
        scope.intro.kofiOpened = true
      }
      // Play online: whether the server is up and how many are trucking on it, from its stats, asked when the start
      // page opens and every minute while it stays open. Only numbers and short text are kept from the answer.
      scope.server = kept.server
      var whole = function (v) { return typeof v === 'number' && isFinite(v) && v >= 0 ? Math.floor(v) : null }
      var short = function (v, max) { return typeof v === 'string' && v.trim() ? v.trim().slice(0, max) : null }
      scope.readServer = function (stats, now) {
        var s = stats && typeof stats === 'object' ? stats : {}
        var updated = typeof s.updated === 'string' && typeof Date.parse === 'function' ? Date.parse(s.updated) : NaN
        var fresh = isFinite(updated) && now - updated < STALE_MS
        var info = s.server && typeof s.server === 'object' ? s.server : {}
        return {
          status: s.sample !== true && info.online === true && fresh ? 'online' : 'offline', at: now,
          players: Array.isArray(s.players) ? Math.min(s.players.length, 999) : null, max: whole(info.maxPlayers),
          name: short(typeof info.name === 'string' ? info.name.replace(/\^[0-9a-z]/gi, '') : null, 60), season: s.season && whole(s.season.number), day: s.season && whole(s.season.day),
          truckers: s.season && whole(s.season.truckers)
        }
      }
      var checkServer = function () {
        var now = Date.now()
        if (kept.server.asking || (kept.server.at !== null && now - kept.server.at < STATS_EVERY_MS)) return
        var done = function (next) {
          kept.server.asking = false
          scope.$evalAsync(function () { for (var k in next) kept.server[k] = next[k] })
        }
        if (typeof fetch !== 'function') return done({ status: 'unknown', at: now })
        kept.server.asking = true
        fetch(STATS_URL, { cache: 'no-store' })
          .then(function (r) { if (!r.ok) throw new Error('status ' + r.status); return r.json() })
          .then(function (stats) { done(scope.readServer(stats, Date.now())) }, function () { done({ status: 'unknown', at: Date.now() }) })
      }
      scope.toggleOnline = function () {
        scope.intro.online = !scope.intro.online
        if (scope.intro.online) checkServer()
      }
      // The live server page or the Discord: opened in the browser where the game can, and copied in case it can't.
      scope.openLink = function (which) {
        var url = LINKS[which]
        if (!url) return
        call('if openWebBrowser then openWebBrowser("' + url + '") end setClipboard("' + url + '")')
        scope.intro.linkOpened = which
      }
      // Real businesses as drop-offs: when a town job's town has none yet, the game asks (load.lookup)
      // and the HUD, which can reach the web, asks OpenStreetMap's free Overpass server for one named
      // business there that suits the load. Picked by a fixed rule, so every player gets the same one,
      // then moved to the nearest road, where the truck stops. At most two small questions per town;
      // the game remembers the answer. When the web cannot be reached the town's usual drop-off stays.
      var OVERPASS = 'https://overpass-api.de/api/interpreter'
      var businessKind = function (t) {
        if (!t) return null
        if (t.amenity === 'fuel') return 'fuel'
        if (/^(supermarket|wholesale)$/.test(t.shop)) return 'supermarket'
        if (/^(hardware|doityourself)$/.test(t.shop)) return 'hardware'
        if (t.shop === 'trade' || t.craft === 'builder') return 'builders'
        if (/^(car_parts|tyres)$/.test(t.shop)) return 'car_parts'
        if (t.shop === 'car_repair') return 'garage'
        if (/^(garden_centre|agrarian)$/.test(t.shop)) return 'garden'
        if (t.place === 'farm' || t.landuse === 'farmyard') return 'farm'
        if (/^(fuel|fuel_depot|oil|oil_terminal|refinery|petroleum_terminal)$/.test(t.industrial)) return 'terminal'
        if (t.industrial === 'depot') return 'depot'
        if (t.building === 'warehouse' || /^(warehouse|logistics)$/.test(t.industrial)) return 'warehouse'
        if (t.man_made === 'works' || /^(factory|manufacturing)$/.test(t.industrial)) return 'factory'
        return null
      }
      // The kinds that suit each good, best first.
      var BUSINESS_FOR = {
        parts: ['car_parts', 'garage', 'warehouse', 'factory', 'hardware', 'depot'],
        bricks: ['builders', 'hardware', 'warehouse', 'factory', 'depot'],
        water: ['farm', 'garden', 'supermarket', 'warehouse'],
        fuel: ['fuel', 'depot', 'farm'],
        // Where a fuel run loads: a fuel terminal, a depot or a truck stop in the depot town.
        fuelhub: ['terminal', 'depot', 'fuel'],
        other: ['warehouse', 'factory', 'depot', 'supermarket']
      }
      var businessQuery = function (lat, lon, metres) {
        var at = '(around:' + Math.round(metres) + ',' + lat.toFixed(6) + ',' + lon.toFixed(6) + ')[name]'
        return '[out:json][timeout:15];(' +
          'nwr' + at + '[shop~"^(supermarket|wholesale|hardware|doityourself|trade|car_parts|tyres|car_repair|garden_centre|agrarian)$"];' +
          'nwr' + at + '[amenity=fuel];nwr' + at + '[craft=builder];nwr' + at + '[industrial];' +
          'nwr' + at + '[building=warehouse];nwr' + at + '[man_made=works];nwr' + at + '[landuse=farmyard];nwr' + at + '[place=farm];' +
          ');out center tags 300;'
      }
      var roadQuery = function (lat, lon, metres) {
        return '[out:json][timeout:15];way(around:' + (metres || 80) + ',' + lat.toFixed(6) + ',' + lon.toFixed(6) + ')' +
          '[highway~"^(trunk|primary|secondary|tertiary|unclassified|residential|service|living_street|road)$"];out geom 40;'
      }
      var hashOf = function (text) {
        var h = 7
        for (var i = 0; i < text.length; i++) h = (h * 31 + text.charCodeAt(i)) % 2147483647
        for (var j = 0; j < 4; j++) h = (h * 48271) % 2147483647
        return h
      }
      // The businesses that suit the good, in the order to try them: the best kind found first, and
      // within each kind a fixed rotation from the town and good, so the pick is the same for everyone.
      scope.businessCandidates = function (elements, key, good) {
        var wanted = BUSINESS_FOR[good] || BUSINESS_FOR.other
        var byKind = {}
        ;(elements || []).forEach(function (e) {
          var t = e && e.tags, at = e && (e.center || e)
          var kind = businessKind(t)
          if (!kind || wanted.indexOf(kind) < 0 || !t.name || typeof at.lat !== 'number' || typeof at.lon !== 'number') return
          ;(byKind[kind] = byKind[kind] || []).push({ id: e.type + '/' + e.id, name: String(t.name), kind: kind, lat: at.lat, lon: at.lon })
        })
        var out = []
        wanted.forEach(function (kind) {
          var list = (byKind[kind] || []).sort(function (a, b) { return a.id < b.id ? -1 : a.id > b.id ? 1 : 0 })
          var start = list.length ? hashOf(key + ':' + kind) % list.length : 0
          for (var i = 0; i < list.length; i++) out.push(list[(start + i) % list.length])
        })
        return out
      }
      // The point on the nearest road to a business, within 80 m, or null.
      scope.nearestRoad = function (ways, lat, lon, within) {
        within = within || 80
        var kx = 111320 * Math.cos(lat * Math.PI / 180), ky = 110540
        var best = null
        ;(ways || []).forEach(function (w) {
          var g = (w && w.geometry) || []
          for (var i = 1; i < g.length; i++) {
            var ax = (g[i - 1].lon - lon) * kx, ay = (g[i - 1].lat - lat) * ky
            var bx = (g[i].lon - lon) * kx, by = (g[i].lat - lat) * ky
            var dx = bx - ax, dy = by - ay, len = dx * dx + dy * dy
            var t = len > 0 ? Math.max(0, Math.min(1, -(ax * dx + ay * dy) / len)) : 0
            var px = ax + t * dx, py = ay + t * dy, d = Math.sqrt(px * px + py * py)
            if (d <= within && (!best || d < best.d)) best = { d: d, lat: lat + py / ky, lon: lon + px / kx }
          }
        })
        return best
      }
      var overpass = function (query) {
        if (typeof fetch !== 'function') return Promise.reject(new Error('no fetch'))
        return fetch(OVERPASS, { method: 'POST', body: 'data=' + encodeURIComponent(query),
          headers: { 'Content-Type': 'application/x-www-form-urlencoded' } })
          .then(function (r) { if (!r.ok) throw new Error('overpass ' + r.status); return r.json() })
          .then(function (j) {
            // A query that ran out of time still answers 200, with a remark and no elements: a failure, not "none".
            if (j && typeof j.remark === 'string' && /runtime error|timed out|out of memory/i.test(j.remark)) throw new Error('overpass ' + j.remark)
            return (j && j.elements) || []
          })
      }
      scope.lookUpBusiness = function (want) {
        if (!want || !/^[a-z0-9_]+:[a-z0-9_]+$/.test(String(want.key)) || kept.businessAsked[want.key]) return null
        if (typeof want.latitude !== 'number' || typeof want.longitude !== 'number') return null
        kept.businessAsked[want.key] = true
        var tryRoads = function (list, i) {
          if (i >= Math.min(list.length, 3)) return Promise.resolve(null)
          var b = list[i]
          return overpass(roadQuery(b.lat, b.lon)).then(function (ways) {
            var road = scope.nearestRoad(ways, b.lat, b.lon)
            return road ? { name: b.name, kind: b.kind, lat: road.lat, lon: road.lon } : tryRoads(list, i + 1)
          })
        }
        var search = function (metres, wider) {
          return overpass(businessQuery(want.latitude, want.longitude, metres)).then(function (elements) {
            return tryRoads(scope.businessCandidates(elements, want.key, want.good), 0)
          }).then(function (found) {
            if (found || !wider) return found
            return search(wider, null)
          })
        }
        return search(want.metres || 1500, want.widerMetres || 3000).then(function (found) {
          if (found) {
            core('setBusiness("' + want.key + '","' + encodeURIComponent(found.name.slice(0, 120)) + '","' + found.kind + '",' +
              found.lat.toFixed(7) + ',' + found.lon.toFixed(7) + ')')
          } else core('noBusiness("' + want.key + '")')
        }, function () { /* No answer from the web: the town's usual drop-off stays for this game. */ })
      }
      scope.$on('EarthFreightManualSave', function (event, status) {
        scope.$evalAsync(function () { scope.data.manualSaveStatus = status })
      })
      scope.$on('EarthFreightState', function (event, data) {
        if (disposed || !data || typeof data.state !== 'string') return
        lastMessage = Date.now()
        scope.$evalAsync(function () {
          if (disposed) return
          // Compared with the last state any app saw, so a rebuilt app does not reopen a tab.
          follow(kept.last || {}, data)
          syncDistance(data)
          kept.last = data
          scope.data = data
          syncAdmin(data)
          syncRace(data)
          if (data.load && data.load.lookup) scope.lookUpBusiness(data.load.lookup)
          if (data.fuelRuns && data.fuelRuns.lookup) scope.lookUpBusiness(data.fuelRuns.lookup)
        })
      })
      mount(true)
      var heartbeat = setInterval(function () {
        if (disposed) return
        mount(true)
        if (scope.intro.open) checkServer()
        if (Date.now() - lastMessage > 6000) {
          scope.$evalAsync(function () {
            if (disposed) return
            scope.data = {
              state: 'EARTH_UNAVAILABLE', stateLabel: 'WAITING FOR EARTH FREIGHT SIM', saveAllowed: false,
              sessionStatus: 'Worldwide Trucking Career is not responding. Check that the mod is enabled, then reload it.'
            }
          })
        }
      }, 3000)
      scope.$on('$destroy', function () {
        disposed = true
        fitBox(false)
        if (startPage && startPage.parentNode) startPage.parentNode.removeChild(startPage)
        if (helpPage && helpPage.parentNode) helpPage.parentNode.removeChild(helpPage)
        if (boardPage && boardPage.parentNode) boardPage.parentNode.removeChild(boardPage)
        if (deskPage && deskPage.parentNode) deskPage.parentNode.removeChild(deskPage)
        if (placementPanel && placementPanel.parentNode) placementPanel.parentNode.removeChild(placementPanel)
        scope.typing(false)
        clearInterval(heartbeat)
        mount(false)
      })
    }
  }
}])
