/* global angular, bngApi */
angular.module('beamng.apps').directive('earthFreightHud', ['$rootScope', '$compile', '$injector', function ($rootScope, $compile, $injector) {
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
  var TOUR_SEEN = 'earthFreight.tourSeen'
  try { kept.tourSeen = window.localStorage.getItem(TOUR_SEEN) === '1' } catch (e) {}
  var HELP_SEEN = 'earthFreight.helpSeen'
  kept.help = { sections: [], status: 'none', at: null, seen: false }
  try { kept.help.seen = window.localStorage.getItem(HELP_SEEN) === '1' } catch (e) {}
  // The Town tab's Distance filter, kept the same way: any, short, medium or long.
  var DISTANCE = 'earthFreight.jobDistance'
  var DISTANCES = ['any', 'short', 'medium', 'long']
  // Lua sends an empty list as {} (an object), which has no .some or .length: treat anything that is not an array
  // as empty, so the HUD never throws on it every time it refreshes.
  var listOf = function (v) { return Array.isArray(v) ? v : [] }
  var storedDistance = function (fallback) {
    fallback = fallback || 'any'
    try { var v = window.localStorage.getItem(DISTANCE); return DISTANCES.indexOf(v) >= 0 ? v : fallback } catch (e) { return fallback }
  }
  var storeDistance = function (v) { try { window.localStorage.setItem(DISTANCE, v) } catch (e) {} }
  // Which half of the Town page's filter row is picked, kept the same way: 'map' (a distance: the jobs map) or
  // 'contracts' (the Contracts cards).
  var KIND = 'earthFreight.jobKind'
  var KINDS = ['map', 'contracts']
  var storedKind = function () {
    try { var v = window.localStorage.getItem(KIND); return KINDS.indexOf(v) >= 0 ? v : 'map' } catch (e) { return 'map' }
  }
  var storeKind = function (v) { try { window.localStorage.setItem(KIND, v) } catch (e) {} }
  // Kilometres or miles: BeamNG's own Units setting (Options, Display), which the game sends with every view
  // (data.measurements). Kilometres until it does. Only the words change: the game, its saves and the server all work in km.
  var METRES_PER_MILE = 1609.344
  kept.units = 'km'
  // Which folding sections the player opened or closed, by name, kept the same way. Nearby and the
  // heli's towns and jobs start open; the rest start closed.
  var FOLDS = 'earthFreight.hudFolds'
  var FOLD_DEFAULTS = { fuelruns: true, nearby: true, helitowns: true, heliboard: true, landrace: true, leaderboard: true, halloffame: true, fleet: true, licence: true }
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
  var GATE_SOUND = '/ui/modules/apps/TruckingCareerDC/gate_open.wav'
  // The title music (MadMerick's title track), looping on the start page at 80% volume.
  var MUSIC = '/ui/modules/apps/TruckingCareerDC/title_music.wav'
  var MUSIC_KEY = 'earthFreight.titleMusic'
  var MUSIC_VOLUME = 0.8
  var MUSIC_FADE_MS = 6000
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
  // MadMerick's Hover Rhino sounds (online, the Heli tab's flying truck): the hum loops all the time it flies; a thrust
  // sound starts from the beginning on each press of Thrust up or Thrust down and fades out over RHINO_FADE_MS when the
  // key is let go.
  var RHINO_HUM_SOUND = '/ui/modules/apps/TruckingCareerDC/rhino_hover.wav'
  var RHINO_UP_SOUND = '/ui/modules/apps/TruckingCareerDC/rhino_thrust_up.wav'
  var RHINO_DOWN_SOUND = '/ui/modules/apps/TruckingCareerDC/rhino_thrust_down.wav'
  var RHINO_HUM_VOLUME = 0.6, RHINO_THRUST_VOLUME = 0.8, RHINO_FADE_MS = 400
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
    // The licence class the car is with these parts, red when it is above the player's licence.
    if (data.licence) line(box, String(data.licence), 'margin-top:4px;font-size:13px;color:' + (data.licenceOver ? '#eb5757;font-weight:bold;' : '#c9d6d2;'))
    var serial = parseInt(data.serial, 10)
    var lua = function (body) {
      if (typeof bngApi !== 'undefined' && bngApi.engineLua) bngApi.engineLua('if earthFreight_core then earthFreight_core.' + body + ' end')
    }
    // Pay asks once more, as on the Garage tab, then pays this bill. Paid, Lua closes the parts menu.
    var buttons = document.createElement('div')
    buttons.style.cssText = 'display:flex;flex-wrap:wrap;gap:8px;margin-top:10px;'
    var cost = typeof data.cost === 'number' && isFinite(data.cost) ? data.cost : null
    if (data.payAllowed && serial > 0 && cost !== null) {
      var amount = '$' + Math.round(cost).toLocaleString('en-US')
      var pay = document.createElement('button')
      pay.type = 'button'
      pay.textContent = 'Pay ' + amount
      pay.style.cssText = 'padding:7px 14px;background:#f2c94c;color:#0c1318;font-weight:bold;' +
        'border:none;border-radius:4px;cursor:pointer;'
      var asked = false
      pay.onclick = function () {
        if (!asked) { asked = true; pay.textContent = 'Yes, pay ' + amount; return }
        pay.disabled = true
        pay.textContent = 'Paying...'
        lua('payPartsBill(' + serial + ')')
      }
      buttons.appendChild(pay)
    }
    // Undo and leave puts the paid parts back and closes the parts menu: nothing is charged, so it does not ask twice.
    if (serial > 0) {
      var undo = document.createElement('button')
      undo.type = 'button'
      undo.textContent = 'Undo and leave'
      undo.style.cssText = 'padding:7px 14px;background:transparent;color:#f2f6f5;font-weight:bold;' +
        'border:1px solid #c9d6d2;border-radius:4px;cursor:pointer;'
      undo.onclick = function () {
        undo.disabled = true
        undo.textContent = 'Undoing...'
        lua('undoPartsBill(' + serial + ')')
      }
      buttons.appendChild(undo)
    }
    if (buttons.children.length) box.appendChild(buttons)
    line(box, String(data.hint || ''), 'margin-top:6px;color:#c9d6d2;font-size:13px;')
    document.body.appendChild(box)
    bill = box
    if (serial > 0) lua('partsBillShown(' + serial + ')')
  }
  // A car picked in the game's vehicle menu that is above the player's licence: a box over the menu, like the parts bill,
  // with the licence the car needs and the one held. Pick another closes the box and leaves the menu open; Get my car
  // back gives the car back and closes the menu. Lua closes the box once that car is gone or the menu has closed. It is
  // left up when the HUD is built again, which the vehicle menu does as it swaps the car.
  var tooBig = null
  var closeTooBig = function () {
    if (tooBig && tooBig.parentNode) tooBig.parentNode.removeChild(tooBig)
    tooBig = null
  }
  var showTooBig = function (data) {
    closeTooBig()
    if (typeof document === 'undefined' || !document.body) return
    var red = '#eb5757'
    var box = document.createElement('div')
    box.setAttribute('role', 'alert')
    box.style.cssText = 'position:fixed;top:12%;left:50%;transform:translateX(-50%);z-index:2147483647;' +
      'width:440px;max-width:80vw;padding:14px 18px;background:rgba(12,19,24,.96);color:#f2f6f5;' +
      'border:3px solid ' + red + ';border-radius:10px;box-shadow:0 0 24px rgba(0,0,0,.7);' +
      'font:15px/1.4 sans-serif;pointer-events:auto;'
    line(box, 'ABOVE YOUR LICENCE', 'font-weight:bold;letter-spacing:1px;font-size:13px;color:' + red + ';')
    line(box, String(data.name || ''), 'font-weight:bold;font-size:20px;margin-top:2px;overflow-wrap:anywhere;')
    var badge = function (cls, colour) {
      var row = document.createElement('div')
      row.style.cssText = 'display:flex;gap:8px;align-items:center;margin-top:6px;'
      var b = document.createElement('b')
      b.textContent = String(cls.id || '')
      b.style.cssText = 'padding:0 6px;border-radius:3px;background:' + colour + ';color:#0a0f15;'
      row.appendChild(b)
      return row
    }
    if (data.need) {
      var needRow = badge(data.need, red)
      line(needRow, 'This needs a ' + data.need.name + ' licence.', 'font-weight:bold;color:' + red + ';')
      box.appendChild(needRow)
    }
    if (data.held) {
      var heldRow = badge(data.held, '#f2c94c')
      line(heldRow, 'Yours is ' + data.held.name + '.', '')
      box.appendChild(heldRow)
    }
    if (!data.need && data.text) line(box, String(data.text), 'margin-top:6px;color:' + red + ';')
    if (data.hint) line(box, String(data.hint), 'margin-top:6px;color:#c9d6d2;font-size:13px;')
    var lua = function (body) {
      if (typeof bngApi !== 'undefined' && bngApi.engineLua) bngApi.engineLua('if earthFreight_core then earthFreight_core.' + body + ' end')
    }
    var buttons = document.createElement('div')
    buttons.style.cssText = 'display:flex;flex-wrap:wrap;gap:8px;margin-top:10px;'
    var button = function (text, css, onclick) {
      var b = document.createElement('button')
      b.type = 'button'
      b.textContent = text
      b.style.cssText = 'padding:7px 14px;font-weight:bold;border-radius:4px;cursor:pointer;' + css
      b.onclick = onclick
      buttons.appendChild(b)
    }
    button('Pick another', 'background:#f2c94c;color:#0c1318;border:none;', closeTooBig)
    button('Get my car back', 'background:transparent;color:#f2f6f5;border:1px solid #c9d6d2;', function () {
      closeTooBig()
      lua('tooBigBack()')
    })
    box.appendChild(buttons)
    line(box, 'Pick another car in this menu, or get your own car back. Nothing has been paid.', 'margin-top:6px;color:#c9d6d2;font-size:13px;')
    document.body.appendChild(box)
    tooBig = box
    var serial = parseInt(data.serial, 10)
    if (serial > 0) lua('tooBigShown(' + serial + ')')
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
  $rootScope.$on('EarthFreightTooBig', function (event, data) {
    if (data && data.open) showTooBig(data); else closeTooBig()
  })
  $rootScope.$on('EarthFreightPartsBill', function (event, data) {
    if (data && data.open) showBill(data); else closeBill()
  })
  return {
    templateUrl: '/ui/modules/apps/TruckingCareerDC/app.html',
    replace: true,
    link: function (scope, element) {
      'use strict'
      mountJobsMaps(scope, element, $compile, $injector)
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
      }
      // Each part of the game is a tab: one view on one of the desk's pages.
      scope.tabs = [{ id: 'insurance', label: 'Insurance' }, { id: 'route', label: 'Route' }, { id: 'town', label: 'Town' }, { id: 'garage', label: 'Garage' },
        { id: 'relocate', label: 'Relocate' }, { id: 'heli', label: 'Heli' }, { id: 'plane', label: 'Hire EF-3 Jahash' }, { id: 'rocket', label: 'Hire EF-4 Rocket' }, { id: 'home', label: 'Base' }, { id: 'tour', label: 'World Tour' },
        { id: 'streetview', label: 'Street View' }, { id: 'radio', label: 'Radio' }, { id: 'stickman_gps', label: 'Stickman GPS' }, { id: 'mayday', label: 'Mayday Rescue' },
        { id: 'race', label: 'Land Race' }, { id: 'trials', label: 'Time Trials' }]
      // The desk's pages, down its left side. A page with more than one tab shows them as buttons along its top.
      // The four main pages come first and big; the extras (minor) sit under them in a smaller More list.
      // Jobs shows its two tabs on one page: your job on top, then the town's board, then the towns nearby.
      scope.pages = [{ id: 'jobs', label: 'Jobs', tabs: ['town', 'route'] }, { id: 'garage', label: 'Garage', tabs: ['garage'] },
        { id: 'insurance', label: 'Insurance', tabs: ['insurance'] },
        { id: 'travel', label: 'Relocate', tabs: ['relocate', 'heli', 'plane'] }, { id: 'base', label: 'Base', tabs: ['home'] },
        { id: 'tour', label: 'World Tour', tabs: ['tour'] },
        // Mayday Rescue's page only shows while the server has a call out.
        { id: 'mayday', label: 'Mayday Rescue', tabs: ['mayday'] },
        { id: 'trials', label: 'Time Trials', tabs: ['trials'], minor: true }, { id: 'race', label: 'Land Race', tabs: ['race'], minor: true },
        { id: 'streetview', label: 'Street View', tabs: ['streetview'], minor: true }, { id: 'radio', label: 'Radio', tabs: ['radio'], minor: true },
        { id: 'stickman_gps', label: 'Stickman GPS', tabs: ['stickman_gps'], minor: true }]
      scope.mainPages = scope.pages.filter(function (p) { return !p.minor })
      scope.minorPages = scope.pages.filter(function (p) { return p.minor })
      // Mayday Rescue is a server event: its tab only shows while the server has a call out.
      // The Heli tab hires the Waler, so its button says so (or Rhino Fly for the Hover Rhino).
      scope.tabLabel = function (t, d) { return t && t.id === 'heli' && d && d.heli ? (d.heli.packhorse ? 'Hire EF-2 Waler' : d.heli.truck ? 'Rhino Fly' : t.label) : (t && t.label) }
      scope.letter = { page: 'policy', pages: [['policy','Policy'],['claims','Claims history'],['account','Account history']] }
      // The first registered unit is the driven vehicle, never a parked fleet slot.
      scope.repairStatus = function (p) {
        if (!p) return ''
        var a = p.current || {}
        if (p.pending || a.waiting) return 'amber'
        return a.retry || a.cost > 0 ? 'red' : ''
      }
      var repair = scope.repair = { open: false }
      function syncRepair (p) {
        var unit = p && p.units && p.units[0]
        var current = p && p.current
        var q = p && p.quote
        if (!p || (repair.vehicle && (!unit || unit.key !== repair.vehicle.key || unit.id !== repair.vehicle.id || unit.model !== repair.vehicle.model))) {
          repair.open = false
          repair.sent = null
        }
        repair.vehicle = unit
        repair.quote = unit && q && q.units && q.units[0] === unit.key && current && q.signature === current.signature && q.id === current.id &&
          !current.waiting && q.cost === current.cost && q.licence === current.licence && q.original === current.original && q.charge === current.charge && q.assisted === current.assisted && q.job === current.job && q.score === current.score && q.retry === current.retry ? q : null
        if (!q || q.id !== repair.sent) repair.sent = null
      }
      scope.openRepair = function () {
        var p = scope.data.policy
        if (!p || placingDepot(scope.data)) return
        syncRepair(p)
        if (repair.open || p.repairing) return
        scope.closeDesk()
        repair.open = true
        if (!p.quote && !p.pending && p.confirmed && p.current && p.current.units) scope.policyAction('quote')
      }
      scope.closeRepair = function () {
        repair.open = false
        if (!repair.sent && scope.data.policy) scope.policyAction('cancel')
      }
      scope.canRepair = function (action) {
        var p = scope.data.policy, q = repair.quote
        if (!repair.open || !q || (!q.retry && !(q.cost > 0)) || repair.sent || !p || p.pending || p.problem || !p.confirmed) return false
        return action === 'claim' || (action === 'full' && !q.retry && q.cost > 0 && p.cash >= q.cost && q.assisted)
      }
      scope.policyAction = function (action) {
        if (action === 'claim' || action === 'full') {
          if (!scope.canRepair(action)) return
          repair.sent = repair.quote.id
          repair.open = false
        }
        if (action === 'assess') return scope.openRepair()
        if (!/^(assess|quote|full|claim|cancel|rescue|dismiss)$/.test(action)) return
        scope.coverChoice = null
        core("policyAction('" + action + "')")
      }
      scope.tabShown = function (id) { return id === 'insurance' ? !!(scope.data && scope.data.policy) : id !== 'mayday' || !!(scope.data && scope.data.mayday) }
      scope.tab = kept.tab
      var seeMayday = function (call) {
        if (!call || typeof call.round !== 'number' || kept.maydaySeen === call.round) return
        kept.maydaySeen = call.round
        storeMayday(call.round)
      }
      var freightPanel
      // The Jobs page shows the town's board whenever there is one, so Lua is told 'town' then, and 'route' otherwise.
      function syncFreightPanel (d) {
        d = d || scope.data || {}
        var panel = kept.desk.open && (scope.tab === 'town' || scope.tab === 'route') ? (scope.hasTownPage(d) ? 'town' : 'route') : ''
        if (panel === freightPanel) return
        freightPanel = panel
        core("setFreightPanel('" + panel + "')")
      }
      scope.tourOffer = { seen: !!kept.tourSeen, confirm: false }
      scope.setTab = function (id) {
        scope.tourOffer.confirm = false
        if (id === 'tour' && !scope.tourOffer.seen) {
          scope.tourOffer.seen = kept.tourSeen = true
          try { window.localStorage.setItem(TOUR_SEEN, '1') } catch (e) {}
        }
        scope.tab = kept.tab = id
        syncFreightPanel()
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
      // Which part of the Jobs page shows: 'route' (your job, nearby towns) always, 'town' (the board) in a town.
      scope.jobsPane = function (id) {
        if (scope.pageOf(scope.tab) !== 'jobs') return false
        return scope.pageTabs('jobs').some(function (t) { return t.id === id })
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
      var HELP_FOR = { tour: 'tour', route: 'route', town: 'jobs', garage: 'car', relocate: 'relocate', heli: 'heli', plane: 'jahash', rocket: 'rocket', home: 'base',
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
          return !d.load && listOf(t.jobs).some(function (j) { return j.allowed })
        },
        garage: function (d) {
          return !!d.partsChange || !!d.carChange || d.repairOwed > 0 || !!d.insurance ||
            !!(d.tow && d.tow.owed > 0) || !!trailerStuck(d)
        },
        // Truckers asking to join the player's corp, online.
        home: function (d) { return corpAsks(d) > 0 },
        relocate: function (d) { return !!(d.shipping && d.shipping.booking) },
        heli: function (d) { return !!(d.heli && d.heli.hired && !d.heli.hired.plane && !d.heli.hired.rocket && d.beacon) },
        plane: function (d) { return !!(d.heli && d.heli.hired && d.heli.hired.plane && d.beacon) },
        rocket: function (d) { return !!(d.heli && d.heli.hired && d.heli.hired.rocket && d.beacon) },
        // A new Mayday Rescue call, until the player has looked at it.
        mayday: function (d) { return !!(d.mayday && d.mayday.open && kept.maydaySeen !== d.mayday.round) }
      }
      scope.tabAlert = function (id) { return !!alerts[id] && alerts[id](scope.data || {}) }
      // The dash's Desk button has a dot: red for bad news, gold for anything a
      // tab marks, so the player can tell from the button alone that the desk has something for them.
      if (!kept.hud) kept.hud = {}
      scope.hud = kept.hud
      var radioInviteKey = 'earthFreight.radioInviteHidden'
      try {
        if (window.localStorage.getItem(radioInviteKey) === '1') scope.hud.radioInviteHidden = true
      } catch (e) {}
      scope.dismissRadioInvite = function () {
        scope.hud.radioInviteHidden = true
        try { window.localStorage.setItem(radioInviteKey, '1') } catch (e) {}
      }
      scope.showRadioInvite = function (data) {
        return !!(data.radio && data.balance != null && !scope.hud.radioInviteHidden &&
          !data.radio.cab && !data.radio.open && !data.radio.playing)
      }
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
      var autoHudKey = 'earthFreight.autoInteractionHud'
      scope.autoHud = true
      try { scope.autoHud = window.localStorage.getItem(autoHudKey) !== 'off' } catch (e) {}
      scope.toggleAutoHud = function () {
        scope.autoHud = !scope.autoHud
        try { window.localStorage.setItem(autoHudKey, scope.autoHud ? 'on' : 'off') } catch (e) {}
      }
      scope.openDesk = function (id) {
        if (placingDepot(scope.data)) return

        if (id && scope.tabs.some(function (t) { return t.id === id })) scope.setTab(id)
        kept.desk.open = true
        syncFreightPanel()
        if (scope.tab === 'mayday' && scope.data) seeMayday(scope.data.mayday)
      }
      scope.closeDesk = function () {
        repair.open = false
        scope.tourOffer.confirm = false; kept.desk.open = false; syncFreightPanel() }
      // Stuck? on the dash opens a card under it with Recover rig and the tow. On foot, the card stays up by itself,
      // so Tow car here is always to hand.
      if (!kept.stuck) kept.stuck = { open: false }
      scope.stuck = kept.stuck
      scope.stuckButton = function (d) { d = d || scope.data; return !!(d && (d.recover || d.tow)) }
      scope.toggleStuck = function () { kept.stuck.open = !kept.stuck.open }
      scope.stuckCard = function (d) {
        d = d || scope.data
        if (!d || placingDepot(d) || !scope.stuckButton(d)) return false
        return !!(d.tow && d.tow.onFoot) || kept.stuck.open
      }
      scope.deskBackdrop = function (event) { if (event && event.target === event.currentTarget) { cabCue('close'); scope.closeDesk() } }
      scope.hudAlert = function (d) {
        d = d || scope.data || {}
        if (d.flash && (d.flash.kind === 'cancelled' || d.flash.kind === 'crash')) return 'bad'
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
        scope.closeDesk()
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
      // Cab effects are independent of title music, cash, alarms and race sounds.
      var cabFiles = {
        tap: '01-switch', dial: '02-dial', open: '03-dispatch-open', close: '04-dispatch-close',
        pin: '05-map-pin', route: '06-route-set', manifest: '07-manifest', latch: '08-latch',
        receipt: '09-receipt', saved: '10-saved', caution: '11-caution', declined: '12-declined',
        workshop: '13-workshop', departure: '14-departure', licence: '15-licence'
      }
      var cabKey = 'earthFreight.cabAudio'
      if (!kept.cabAudio) {
        kept.cabAudio = { on: true }
        try { kept.cabAudio.on = window.localStorage.getItem(cabKey) !== 'off' } catch (e) {}
      }
      scope.cabAudio = kept.cabAudio
      var cabPath = function (id) { return '/ui/modules/apps/TruckingCareerDC/cab/' + cabFiles[id] + '.wav' }
      var lastCab = {}
      var cabCue = function (id) {
        if (disposed || !kept.cabAudio.on || !Object.prototype.hasOwnProperty.call(cabFiles, id)) return
        var now = Date.now()
        if (now - lastCab[id] < (id === 'declined' ? 1000 : 75)) return
        lastCab[id] = now
        playSound(cabPath(id), 0.65)
      }
      var prepareCab = function () {
        if (kept.cabAudio.on) Object.keys(cabFiles).forEach(function (id) { loadSound(cabPath(id), 0.65) })
      }
      prepareCab()
      scope.toggleCabAudio = function () {
        kept.cabAudio.on = !kept.cabAudio.on
        try { window.localStorage.setItem(cabKey, kept.cabAudio.on ? 'on' : 'off') } catch (e) {}
        prepareCab()
        cabCue('tap')
      }
      // Only explicit local interactions. Dispatch and its overlays move to
      // the document body, and automatic tab changes must stay silent.
      var cabClick = function (event) {
        var el = event.target && event.target.closest && event.target.closest('button, [data-ef-cab]')
        if (el && !el.disabled && el.hasAttribute('data-ef-cab')) cabCue(el.getAttribute('data-ef-cab'))
      }
      var cabPage = element && element[0] && element[0].ownerDocument
      if (cabPage && cabPage.addEventListener) cabPage.addEventListener('click', cabClick, true)
      scope.$on('EarthFreightCabSound', function (event, data) { if (data) cabCue(data.cue) })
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
      loadSound(GATE_SOUND, 0.7)
      loadSound(CASH_SOUND, 0.6)
      loadSound(EMP_CHARGED_SOUND, 0.6)
      loadSound(LIGHT_SOUND, 0.8)
      loadSound(GO_SOUND, 0.9)
      loadSound(SLOWER_SOUND, 0.9)
      loadSound(NEW_BEST_SOUND, 0.9)
      // The Hover Rhino: its hum loops while data.heli.hired.hum is on (checked with every state), and each thrust
      // press from Lua (EarthFreightRhinoThrust) restarts its sound; let go, it fades.
      var rhinoHum = null
      var syncRhinoHum = function (d) {
        var want = !!(d && d.heli && d.heli.hired && d.heli.hired.hum)
        if (want) {
          if (!rhinoHum && typeof Audio !== 'undefined') {
            try { rhinoHum = new Audio(RHINO_HUM_SOUND); rhinoHum.loop = true; rhinoHum.volume = RHINO_HUM_VOLUME } catch (e) { rhinoHum = null }
          }
          if (rhinoHum && rhinoHum.paused !== false) {
            try {
              var played = rhinoHum.play()
              if (played && played.catch) played.catch(function (e) { soundFailed(RHINO_HUM_SOUND, e) })
            } catch (e) { soundFailed(RHINO_HUM_SOUND, e) }
          }
        } else if (rhinoHum && rhinoHum.paused === false) {
          try { rhinoHum.pause(); rhinoHum.currentTime = 0 } catch (e) {}
        }
      }
      var rhinoThrust = { up: { path: RHINO_UP_SOUND }, down: { path: RHINO_DOWN_SOUND } }
      var stopThrust = function (t, fade) {
        var sound = t.sound
        if (!sound) return
        var mine = t.fade = (t.fade || 0) + 1
        if (!fade) { try { sound.pause() } catch (e) {} return }
        var start = sound.volume, steps = Math.max(1, Math.round(RHINO_FADE_MS / 50)), step = 0
        var tick = function () {
          if (t.fade !== mine) return
          step++
          if (step >= steps) { try { sound.pause() } catch (e) {} return }
          sound.volume = Math.max(0, start * (1 - step / steps))
          setTimeout(tick, 50)
        }
        setTimeout(tick, 50)
      }
      var playThrust = function (which, held) {
        var t = rhinoThrust[which]
        if (!t) return
        if (!held) { stopThrust(t, true); return }
        kept.rhinoThrusts = (kept.rhinoThrusts || 0) + 1
        // Thrust up cuts Thrust down short, and the other way round.
        stopThrust(rhinoThrust[which === 'up' ? 'down' : 'up'], true)
        try {
          var sound = loadSound(t.path, RHINO_THRUST_VOLUME)
          if (!sound) return
          t.sound = sound
          t.fade = (t.fade || 0) + 1
          sound.volume = RHINO_THRUST_VOLUME
          try { sound.currentTime = 0 } catch (e) {}
          var played = sound.play()
          if (played && played.catch) played.catch(function (e) { soundFailed(t.path, e) })
        } catch (e) { soundFailed(t.path, e) }
      }
      scope.rhinoThrusts = function () { return kept.rhinoThrusts || 0 }
      loadSound(RHINO_UP_SOUND, RHINO_THRUST_VOLUME)
      loadSound(RHINO_DOWN_SOUND, RHINO_THRUST_VOLUME)
      var empBang = function () {
        kept.empBangs = (kept.empBangs || 0) + 1
        playSound(EMP_SOUND, 0.8)
      }
      // Cha-ching: once each time Lua counts money earned, won back or spent on garage parts.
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
        ['heli', function (d) { return !!(d.heli && d.heli.hired && !d.heli.hired.plane && !d.heli.hired.rocket) }],
        ['plane', function (d) { return !!(d.heli && d.heli.hired && d.heli.hired.plane) }],
        ['rocket', function (d) { return !!(d.heli && d.heli.hired && d.heli.hired.rocket) }],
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
        // A depot gate near the player starting to open.
        if (previous && typeof previous.gateSound === 'number' && next.gateSound > previous.gateSound) playSound(GATE_SOUND, 0.7)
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
        // Each time the game is loaded the start page opens once, even when the player is already back at their save
        // (online, the server puts them there), so the title music plays and Back to the road takes them in.
        if ((next.mode === 'start' || next.mode === 'resume') && !kept.loadShown && !urgent(next)) {
          kept.loadShown = true
          if (next.arrived && !scope.intro.open) scope.openIntro(next)
        }
        if ((next.mode === 'start' || next.mode === 'resume') && !next.arrived && !kept.introShown) {
          kept.introShown = true; scope.openIntro(next)
        }
        // A car picked in the game's vehicle menu closed the menu: its bill opens on the Garage tab. The count is kept
        // out here, so a rebuilt HUD does not open it again.
        if (typeof next.carBillShown === 'number' && next.carBillShown !== kept.carBillShown) {
          var firstSeen = kept.carBillShown === undefined && !(previous && previous.state)
          kept.carBillShown = next.carBillShown
          if (!firstSeen && next.carChange) scope.openDesk('garage')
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
        else if (scope.autoHud && (next.stopped || next.onFoot) && !kept.board.shown && !scope.intro.open && !kept.desk.open) {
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
          if (!scope.autoHud && autoOpen[i][0] === 'town') continue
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
      // The loading curtain (core.lua's loadIn): the title card over the whole screen while BeamNG.Earth's level loads, with
      // one line saying what is happening and the title music. It fades away by itself once the player can take over;
      // Show the game lifts it straight away. Moved onto the page body like the start page, and over it.
      scope.curtain = function (d) { return !!(d && d.loadIn) }
      scope.curtainText = function (d) {
        var text = d && d.loadIn && d.loadIn.text
        return typeof text === 'string' && text ? text : 'Loading'
      }
      scope.skipCurtain = function () {
        if (scope.data) scope.data.loadIn = null
        if (kept.last) kept.last.loadIn = null
        core('skipLoadIn()')
        syncMusic(true)
      }
      var curtainPage = element && element[0] && element[0].querySelector ? element[0].querySelector('.ef-curtain') : null
      if (curtainPage && typeof document !== 'undefined' && document.body) document.body.appendChild(curtainPage)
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
        if (!p || !p.atSource || !Array.isArray(p.runs)) return []
        return p.runs.filter(function (r) { return r.source === p.atSource })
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
      // The title music: loops quietly in the background while the start page is open, as a career loads and whenever
      // the player opens it from Profile. Music: On / Off on the start page turns it off for good on this PC.
      scope.music = { on: true }
      try { scope.music.on = window.localStorage.getItem(MUSIC_KEY) !== 'off' } catch (e) {}
      // One player for the whole game, kept on the window: the game can build a second HUD, or load this file again, without
      // closing the old one, and music each HUD held for itself then played on with nothing left to stop it. owner is the
      // HUD in charge of it: the newest one, or the one the player last pressed something on.
      var title = window.earthFreightTitleMusic || (window.earthFreightTitleMusic = { audio: null, owner: null, fading: 0, fades: 0 })
      var me = title.owner = {}
      // Closing the start page fades the music out over MUSIC_FADE_MS instead of cutting it off.
      // title.fading is the number of the fade under way; a new number makes an older fade's next step do nothing.
      var stopMusic = function () {
        title.fading = 0
        try { title.audio.pause() } catch (e) {}
        title.audio.volume = MUSIC_VOLUME
      }
      var fadeMusic = function () {
        var mine = title.fading = ++title.fades
        var start = title.audio.volume, steps = Math.max(1, Math.round(MUSIC_FADE_MS / 100)), step = 0
        var tick = function () {
          if (title.fading !== mine) return
          step++
          if (step >= steps) { stopMusic(); return }
          title.audio.volume = Math.max(0, start * (1 - step / steps))
          setTimeout(tick, 100)
        }
        setTimeout(tick, 100)
      }
      // A WAV, like every other HUD sound (the game's browser didn't play it as Ogg), loaded as the HUD starts so it is
      // ready the moment the start page opens.
      var loadMusic = function () {
        if (title.audio || typeof Audio === 'undefined') return title.audio
        try {
          var music = new Audio(MUSIC)
          music.loop = true
          music.preload = 'auto'
          music.volume = MUSIC_VOLUME
          if (typeof music.load === 'function') music.load()
          title.audio = music
        } catch (e) { title.audio = null }
        return title.audio
      }
      var wantMusic = function () { return !!(scope.music.on && ((scope.intro && scope.intro.open) || scope.curtain(scope.data))) }
      var syncMusic = function (fade) {
        if (!title.owner) title.owner = me
        if (title.owner !== me) return
        if (wantMusic()) {
          if (!loadMusic()) return
          // Opened again while fading out: back to full volume and carry on.
          if (title.fading) { title.fading = 0; title.audio.volume = MUSIC_VOLUME }
          if (title.audio.paused === false) return
          try {
            var played = title.audio.play()
            if (played && played.catch) played.catch(function (e) { soundFailed(MUSIC, e) })
          } catch (e) { soundFailed(MUSIC, e) }
        } else if (title.audio && title.audio.paused === false) {
          if (fade && scope.music.on) { if (!title.fading) fadeMusic(); return }
          stopMusic()
        }
      }
      scope.toggleMusic = function () {
        scope.music.on = !scope.music.on
        try { window.localStorage.setItem(MUSIC_KEY, scope.music.on ? 'on' : 'off') } catch (e) {}
        title.owner = me
        syncMusic()
      }
      if (scope.music.on) loadMusic()
      // A HUD rebuilt while the start page is open carries on with it.
      syncMusic()
      fit()
      scope.openIntro = function (d) {
        if (scope.closeHelp) scope.closeHelp()
        if (loadHelp) loadHelp()
        // The name the player typed before, or online the name they joined the server with, kept when they close the page.
        var known = d || scope.data || {}
        scope.intro.name = known.playerName || scope.cleanName(known.onlineName) || ''
        scope.intro.open = true
        title.owner = me
        syncMusic()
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
        title.owner = me
        syncMusic(true)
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
        'You start on a Learner licence, which covers light cars with no trailer. Drive {licenceC} km and buy your Car licence for {licencePriceC}, then keep driving and buying to move up, class by class, to semis and road trains. See Licence on the Garage page.',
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
      // Folding sections. One that needs the player (money owed, a confirm waiting) is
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
      scope.cabPin = function () { cabCue('pin') }
      scope.toggleJob = function (id) { kept.openJob = kept.openJob === id ? null : id }
      // The filter row at the top of the Town page (MadMerick, 19 Dec: "you only see the map and filters, then see the
      // job details only when you select one on the map"): Any, Short, Medium and Long show the jobs map with the town
      // jobs that far as pins, and a job's card only once its pin is picked. Contracts shows no map, only cards: the
      // jobs that move you to their start (dangerous contracts and the beacon), fuel runs, power runs and VIP Race
      // Transit. Contracts shows only when it has jobs. Away from a town the distances give way to Nearby (nearbyFirst).
      if (!kept.kind) kept.kind = storedKind()
      if (!kept.mapFit) kept.mapFit = 0
      scope.kindCount = function (id, d) {
        d = d || scope.data
        if (!d) return 0
        if (id === 'all') return scope.kindCount('freight', d) + scope.kindCount('contracts', d)
        if (id === 'contracts') return ['dangerous', 'fuel', 'power', 'vip'].reduce(function (n, k) { return n + scope.kindCount(k, d) }, 0)
        var jobs = listOf(d.town && d.town.jobs), n = 0, i
        if (id === 'freight' || id === 'dangerous') {
          for (i = 0; i < jobs.length; i++) if (!!jobs[i].contract === (id === 'dangerous')) n++
          if (id === 'dangerous' && d.beacon && !(scope.boardButton(d) && scope.boardTown(d))) n++
          return n
        }
        if (d.load) return 0
        // An empty list comes from Lua as {} (an object, with no length), so count only arrays.
        var count = function (list) { return Array.isArray(list) ? list.length : 0 }
        if (id === 'fuel') return count(d.fuelRuns && d.fuelRuns.runs)
        if (id === 'power') return count(d.powerRuns && d.powerRuns.runs)
        var vip = listOf(d.vip && d.vip.jobs)
        for (i = 0; i < vip.length; i++) if (!vip[i].done) n++
        return n
      }
      // The row shows in a town (its distances) or when there are contracts to pick.
      scope.filtersShown = function (d) { return !!(d && d.town) || scope.kindCount('contracts', d) > 0 }
      scope.jobKind = function (d) {
        d = d || scope.data
        return kept.kind === 'contracts' && scope.kindCount('contracts', d) > 0 ? 'contracts' : 'map'
      }
      scope.mapMode = function () { return scope.jobKind(scope.data) === 'map' }
      // Out of town with no job, Nearby is the page (MadMerick, 20 Dec: "when not on a job the nearby tab is the most
      // important, it shows where the player needs to go to get a delivery"): first, always open and framed. Contracts
      // still shows the fuel, power and VIP cards instead.
      scope.nearbyFirst = function (d) { return !!(d && !d.load && !d.town && scope.mapMode()) }
      // Out of town with no job, Nearby has its own map: a click on a place sets the GPS there. In a town the jobs map
      // shows the places instead, and on a job Nearby stays a list, so there is never a second map.
      scope.nearbyMap = function (d) {
        return !!(scope.nearbyFirst(d) && d.nearbyMe && typeof d.nearbyMe.latitude === 'number' && d.nearbyRows && d.nearbyRows.length)
      }
      // On a job out of town, the Jobs page leads with a map of the way: you, the drop-off and any loot drop (MadMerick,
      // 24 Dec: "the map should be visible while doing a delivery").
      scope.routeMap = function (d) {
        return !!(d && d.load && !d.town && d.nearbyMe && typeof d.nearbyMe.latitude === 'number')
      }
      scope.setJobKind = function (id) {
        if (KINDS.indexOf(id) < 0) return
        kept.kind = id; storeKind(id)
      }
      // A distance shows the map again and zooms it to fit that distance's jobs, also when it is the one picked already.
      scope.pickDistance = function (id) {
        if (DISTANCES.indexOf(id) < 0) return
        scope.setJobKind('map')
        kept.mapFit++
        if (id !== kept.distance) scope.setJobDistance(id)
      }
      scope.mapFit = function () { return kept.mapFit }
      // The map's full screen button (MadMerick, 19 Dec: "a full screen map (by clicking a button) and be able to collapse
      // back"; "can the map make the centre ui go bigger than normal?"): Dispatch grows to nearly the whole screen and the
      // map fills its page. It only lasts while the map shows; the button again brings it back (Esc is left to the game).
      scope.mapBig = function () { return !!kept.mapBig && scope.mapMode() && scope.jobsPane('town') && !!kept.desk.open }
      scope.toggleMapBig = function () { kept.mapBig = !scope.mapBig() }
      var BIG_DESK = { width: '98vw', maxWidth: '98vw', height: '96vh', maxHeight: '96vh' }, NORMAL_DESK = {}
      scope.deskStyle = function () { return scope.mapBig() ? BIG_DESK : NORMAL_DESK }
      // In a town with no job on board the Jobs page is only the filters, the map and the picked job's card (MadMerick,
      // 19 Dec: "why so much additional stuff here on jobs board"): Nearby and the robber panels show away from towns or
      // with a job on board. Recover rig is on the dash and the Garage tab, not here.
      scope.townQuiet = function (d) { return scope.jobsPane('town') && !!(d && d.town) && !d.load }
      // A picked job's card already shows its GPS turned on, so the GPS line under the page is left out then.
      scope.mapHasCard = function (d) {
        return scope.mapMode() && listOf(d && d.town && d.town.jobs).some(function (j) { return scope.jobOpen(j.id) })
      }
      // Whether a kind, or one town job, shows under the chosen filter.
      scope.showKind = function (id) {
        return scope.mapMode() ? id === 'freight' : id !== 'freight'
      }
      // Jobs the car can't carry (no tank, no cargo box) fold into one line until the player opens it.
      if (!kept.blocked) kept.blocked = { on: false }
      scope.blocked = kept.blocked
      scope.canCarry = function (j) { return !j || j.units !== 0 || kept.blocked.on }
      scope.showJob = function (j) { return scope.showKind(j && j.contract ? 'dangerous' : 'freight') && scope.canCarry(j) }
      // On the map, a job's card shows under it only once its pin is picked; a job with no place on the map keeps its row.
      var onMap = function (j) { return !!(j && j.at && typeof j.at.latitude === 'number' && typeof j.at.longitude === 'number') }
      scope.listJob = function (j) { return scope.showJob(j) && (!scope.mapMode() || scope.jobOpen(j.id) || !onMap(j)) }
      // The line under the map until a pin is picked.
      scope.mapHint = function (d) {
        d = d || scope.data
        if (!scope.mapMode()) return false
        var jobs = listOf(d && d.town && d.town.jobs).filter(function (j) { return scope.showJob(j) && onMap(j) })
        return jobs.length > 0 && !jobs.some(function (j) { return scope.jobOpen(j.id) })
      }
      // One object for each list, reused, so the page's watches see the same thing each time it is asked.
      var folded = { true: { count: 0, names: '' }, false: { count: 0, names: '' } }
      scope.blockedJobs = function (d, board) {
        d = d || scope.data || {}
        var n = 0, names = []
        var add = function (r) { if (r && r.units === 0) { n++; if (names.length < 3) names.push(String(r.good || 'fuel').toLowerCase() + ' to ' + r.to) } }
        var list = function (x) { return Array.isArray(x) ? x : [] }
        list(d.town && d.town.jobs).forEach(function (j) { if (scope.showKind(j.contract ? 'dangerous' : 'freight')) add(j) })
        if (board && scope.boardFuel(d) && scope.showKind('fuel')) list(d.fuelRuns.runs).forEach(add)
        if (board && scope.boardPower(d) && scope.showKind('power')) scope.boardPowerRuns(d).forEach(add)
        if (!n) return null
        var out = folded[!!board]
        out.count = n; out.names = names.join(', ') + (n > names.length ? ' and more' : '')
        return out
      }
      scope.anyCarried = function (list) { return Array.isArray(list) && list.some(scope.canCarry) }
      scope.toggleBlocked = function () { kept.blocked.on = !kept.blocked.on }
      scope.goodNames = function (dots) { return (dots || []).map(function (g) { return g.name }).join(', ') }
      // The fuel gauge's fill: red under a sixth of a tank.
      var gauge = {}
      scope.fuelStyle = function (f) {
        var share = f && f.capacity > 0 ? Math.max(0, Math.min(1, f.litres / f.capacity)) : 0
        gauge.width = Math.round(share * 100) + '%'
        gauge.background = share < 1 / 6 ? '#eb5757' : '#6fcf97'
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
      scope.flashBad = function (d) { return !!(d && d.flash && (d.flash.kind === 'cancelled' || d.flash.kind === 'crash')) }
      // Every distance on the HUD goes through these, so BeamNG's Units setting changes them all.
      // units(): 'km' or 'mi'. km(metres): the number alone, in the player's unit, to one decimal.
      // dist(metres): '12.3 km' or '7.6 mi'. distKm(km, digits): the same from a number of km, with thousands
      // separated ('1,204 km'), to digits decimals (none unless given). speed(kmh): '80 km/h' or '50 mph'.
      var measure = function () { return scope.data.measurements || {} }
      var quantity = function (v, digits) {
        return Number.isFinite(v) ? v.toLocaleString('en-US', {maximumFractionDigits: digits}) : ''
      }
      scope.volume = function (litres) {
        if (!Number.isFinite(litres)) return ''
        return measure().volume === 'gal' ? quantity(litres / 3.785411784, 2) + ' gal' : quantity(litres, 2) + ' L'
      }
      scope.mass = function (kg) {
        if (!Number.isFinite(kg)) return ''
        return measure().weight === 'lb' ? quantity(kg * 2.20462262, 1) + ' lb' : quantity(kg, 1) + ' kg'
      }
      scope.rate = function (price) {
        if (!Number.isFinite(price)) return ''
        return measure().volume === 'gal' ? (price * 3.785411784).toFixed(2) + '/gal' : price.toFixed(2) + '/L'
      }
      scope.consumption = function (rate) {
        if (!(rate > 0)) return ''
        return measure().consumption === 'MPG' ? quantity(235.214583 / rate, 1) + ' MPG' : quantity(rate, 1) + ' L/100 km'
      }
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
          var bad = d.flash.kind === 'cancelled' || d.flash.kind === 'crash'
          notice.title = d.flash.title; notice.text = d.flash.text
          notice.color = bad ? '#eb5757' : '#6fcf97'; notice.alert = bad; notice.flash = true
          return notice
        }
        if (!d.stateLabel && !d.sessionStatus) return null
        if (d.state === 'READY' && d.arrived && !d.sessionStatus) return null
        notice.title = d.stateLabel || ''; notice.text = d.sessionStatus; notice.color = '#9ccbe8'; notice.alert = false; notice.flash = false
        return notice
      }
      // The dash's arrow on a job: to the drop-off point or the off-road spot, all the way there, until you're in its circle.
      scope.dashArrow = function (d) {
        var l = d && d.load
        if (!l) return null
        if (l.point && !l.point.inZone && l.point.arrow != null) return l.point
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
        if (d.policy) {
          var p = d.policy
          if (p.restored) return note('Outstanding repairs must be settled before driving.', 'Select Repair to continue.', '#eb5757', 'repair', true)
          if (p.restriction && !p.illegal) return note(p.restriction, 'Review in Insurance.', '#eb5757', 'insurance', true)
          if (p.owed > 0) return note('Insurance debt', dollars(p.owed) + ' · Insurance', '#f2c94c', 'insurance')
        }
        if (!d.policy && d.repairOwed > 0) return note('Repair owed:', dollars(d.repairOwed) + ' on the Garage page.', '#f2c94c', 'garage')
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
        // Whenever Lua says the job can be delivered, the button is there, even if the marker says the truck is
        // a little outside the circle. At the drop-off but held back, it shows greyed out with the reason.
        var shop = l && l.business && (l.business.delivery || {})
        if (shop && (l.business.inZone || shop.allowed)) {
          return action(l.bulk ? 'Unload tanker' : 'Deliver \u00b7 ' + dollars(l.pay), shop.problem || l.business.name, shop.allowed, 'deliver')
        }
        var drop = l && l.drop && (l.drop.delivery || {})
        if (drop && (drop.allowed || l.drop.inZone && (!l.contract || l.contract.started))) {
          return action('Deliver \u00b7 ' + dollars(l.pay), drop.problem, drop.allowed, 'deliver')
        }
        var town = d.town && d.town.delivery
        if (town && (town.allowed || l && l.point && l.point.inZone)) {
          return action('Deliver \u00b7 ' + dollars(town.pay), town.allowed ? d.town.name : (town.problem || d.town.name), town.allowed, 'deliver')
        }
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
      // The dash's one big button: the thing to press next, whatever it is. Delivering or picking up comes first, then
      // a crash or a bill, then the jobs board at a pickup point, then a licence that is ready. One object, reused.
      var dashGo = { label: '', allowed: false, kind: '', color: '' }
      var go = function (label, allowed, kind, color) {
        dashGo.label = label; dashGo.allowed = !!allowed; dashGo.kind = kind; dashGo.color = color || ''
        return dashGo
      }
      scope.dashAction = function (d) {
        d = d || scope.data
        if (!d || d.state !== 'READY' && !(d.beacon && d.beacon.inZone)) return null
        var b = scope.bigAction(d)
        if (b) return go(b.label, b.allowed, 'big', b.kind === 'again' ? '' : 'green')
        if (d.insurance) return go('Serious crash: claim insurance', true, 'garage', 'red')
        if (d.partsChange) return go('Parts bill \u00b7 ' + dollars(d.partsChange.cost) + ': pay or undo', true, 'garage')
        if (d.carChange) return go('A bill is waiting: pay or undo', true, 'garage')
        if (scope.boardButton(d)) return go('Open jobs board', true, 'board')
        var lic = d.licence
        if (lic && lic.ready && lic.next) return go('Get ' + lic.next.name + ' licence \u00b7 ' + dollars(lic.next.price), lic.canBuy, 'licence')
        return null
      }
      // The dash's news line: dashAlert, unless the big button already says it (a crash or a bill).
      scope.dashNews = function (d) {
        d = d || scope.data
        var n = scope.dashAlert(d), a = n && scope.dashAction(d)
        if (n && a && a.kind === 'garage' && (d.insurance || d.partsChange || d.carChange)) return null
        return n
      }
      scope.runDashAction = function () {
        var a = scope.dashAction(scope.data)
        if (!a || !a.allowed) return
        if (a.kind === 'garage' || a.kind === 'board') cabCue('open')
        if (a.kind === 'big') scope.runBigAction()
        else if (a.kind === 'garage') scope.openDesk('garage')
        else if (a.kind === 'board') scope.openBoard()
        else if (a.kind === 'licence') scope.buyLicence()
      }
      // The dash's ⋯ menu: Save, Stuck?, Help and the coffee link, kept off the dash until they're wanted.
      if (!kept.dashMenu) kept.dashMenu = { open: false }
      scope.dashMenu = kept.dashMenu
      scope.toggleDashMenu = function () { kept.dashMenu.open = !kept.dashMenu.open }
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
      // The jobs map (earthFreightJobsMap, at the end of this file) shows under a distance whenever a job on the board,
      // or else the town's pickup point, has a place on the map. Before the jobs board opens it maps the pickup point
      // and the places around instead.
      scope.hasJobsMap = function (data) {
        var town = data && data.town
        var jobs = town && Array.isArray(town.jobs) ? town.jobs : []
        for (var i = 0; i < jobs.length; i++) if (jobs[i] && jobs[i].at && typeof jobs[i].at.latitude === 'number') return true
        return !!(town && town.me && town.pickup && town.pickup.at && typeof town.pickup.at.latitude === 'number')
      }
      scope.setJobDistance = function (v) {
        if (DISTANCES.indexOf(v) < 0) return
        restoreDistance = false
        kept.distance = v; storeDistance(v)
        core("setJobDistance('" + v + (freightPanel === 'route' ? "', true)" : "')"))
      }
      var syncDistance = function (data) {
        var distance = data && (data.jobDistance || (data.town && data.town.distance))
        if (DISTANCES.indexOf(distance) < 0) return
        if (restoreDistance && distance !== kept.distance) core("setJobDistance('" + kept.distance + "')")
        restoreDistance = false
        kept.distance = distance
      }
      // Roll: deals the jobs board again, with new drop-offs and pay, once between deliveries (core.lua rollJobs).
      scope.rollJobs = function () {
        if (!scope.boardTown(scope.data) || scope.data.load || scope.data.town.rolled) return
        core('rollJobs()')
      }
      scope.hasOutside = function (list) { return listOf(list).some(function (j) { return !!j.outside }) }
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
        return listOf(d && d.powerRuns && d.powerRuns.sources).filter(function (s) { return s.name || s.searching })
      }
      // The places on the jobs board's power list: every one but the one the board is at, whose runs it loads.
      scope.otherPowerSources = function (d) {
        var at = scope.boardPower(d) ? d.powerRuns.atSource : null
        return scope.powerSources(d).filter(function (s) { return s.id !== at })
      }
      scope.sourceRuns = function (d, s) {
        return listOf(d && d.powerRuns && d.powerRuns.runs).filter(function (r) { return r.source === s.id })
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
      // Before the VIP gets in: the route from the pickup to the drop-off. Stopping there doesn't start the clock.
      scope.vipGpsRoute = function (j) { if (vipId(j) && scope.data.gpsAllowed) core('vipGpsRoute(' + j.id + ')') }
      // The GPS on a VIP job's row: the pickup, or once there, the route on to the drop-off. It sits on the row, so
      // it doesn't open or close the row too.
      scope.vipGpsRow = function (j, event) {
        if (event && event.stopPropagation) event.stopPropagation()
        if (j && j.atPickup) scope.vipGpsRoute(j)
        else scope.vipGps(j)
      }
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
      // Light the Fuel box at a pump when Refuel can fill the tank, so first-time players see where to refuel (MadMerick, 27 Dec).
      scope.refuelLit = function (d) { var r = d && d.refuel; return !!(r && r.allowed && !r.full && r.atPump) }
      scope.showReview = function () { scope.closeDesk(); scope.reviewOpen = true }
      scope.dismissReview = function () {
        scope.reviewOpen = false
        if (scope.data.policy && scope.data.policy.notice) scope.policyAction('dismiss')
      }
      function selectVehicle () {
        scope.dismissReview()
        scope.openDesk('garage')
        setTimeout(function () {
          var bays = typeof document !== 'undefined' && document.querySelector && document.querySelector('.ef-garage .ef-prows')
          if (bays && bays.scrollIntoView) bays.scrollIntoView({block:'center'})
        }, 0)
      }
      scope.changeVehicle = function () {
        var d = scope.data
        if (!d.policy || !d.policy.illegal || scope.awaitingAbandon) return
        if (!d.abandonAllowed) return selectVehicle()
        scope.awaitingAbandon = !!d.abandonArmed
        scope.abandonJob()
      }
      scope.abandonJob = function () { if (scope.data.abandonAllowed) core('abandonJob()') }
      scope.recoverRig = function () { if (scope.data.recover && !scope.data.recover.problem) core('recoverRig()') }
      // The special delivery: the EMP at the nearest Raider, one of the run's charges.
      scope.closeRaiderCaught = function () { if (scope.data.raiderCaught) core('closeRaiderCaught()') }
      scope.closeDesertDone = function () { if (scope.data.desertDone) core('closeDesertDone()') }
      scope.empRaider = function () { if (scope.data.desert && scope.data.desert.emp) core('empHotkey()') }
      // Heli flights: hire asks Lua to confirm, and so does Back to my car.
      scope.hireHeli = function () { if (scope.data.heli && scope.data.heli.hireAllowed) core('hireHeli()') }
      scope.hirePlane = function () { var p = scope.data.heli && scope.data.heli.plane; if (p && p.hireAllowed) core("hireHeli('plane')") }
      scope.hireRocket = function () { var r = scope.data.heli && scope.data.heli.rocket; if (r && r.hireAllowed) core("hireHeli('rocket')") }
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
      // The GPS button on a job's row: a business job, a dangerous contract or a town. It sits on the row, so
      // pressing it doesn't open or close the job.
      scope.gpsJob = function (j, event) {
        if (event && event.stopPropagation) event.stopPropagation()
        if (!j || j.drop) return
        if (j.network) scope.gpsToFreightDrop(j.id)
        else if (j.contract) { if (!j.contract.special) scope.gpsToContract(j.contract.id) }
        else scope.gpsToTown(j.toId)
      }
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
      // The Relocate tab is a loading dock: its tiles and buttons open one drawer at a time, like the Garage's tool board.
      scope.rTool = function (id) { kept.relocateTool = kept.relocateTool === id ? null : id }
      scope.rToolOpen = function (id) { return kept.relocateTool === id }
      // Your base: one base is booked at once; several open the list to pick from.
      scope.pickBase = function () {
        var list = scope.data.shipping && scope.data.shipping.bases
        if (!list || !list.length) return
        if (list.length === 1) scope.bookShipping(list[0].id)
        else scope.rTool('bases')
      }
      // Dollars in a few characters, for the price ladder: $300, $1.4k, $30k.
      scope.shortMoney = function (n) {
        if (typeof n !== 'number' || !isFinite(n)) return ''
        if (n < 1000) return '$' + Math.round(n)
        var k = n / 1000
        return '$' + (k < 10 && Math.round(k * 10) % 10 ? k.toFixed(1) : String(Math.round(k))) + 'k'
      }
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
      scope.trialRepair = function () { var r = trialRun(); if (r && r.repairAllowed) { if (scope.data.policy) scope.openRepair(); else core('trialRepair()') } }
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
      scope.controlCabRadio = function (action) {
        if (!scope.data.radio || ['enable', 'disable', 'power', 'up', 'down', 'prev', 'next', 'scan', 'follow', 'main',
          'preset1', 'preset2', 'preset3', 'preset4', 'preset5', 'preset6',
          'save1', 'save2', 'save3', 'recall1', 'recall2', 'recall3', 'clear1', 'clear2', 'clear3'].indexOf(action) < 0) return
        core("controlCabRadio('" + action + "')")
      }
      scope.cabStatus = function (cab) {
        if (!cab.connected) return 'Start TruckingRadio.exe'
        if (!cab.power) return 'Off'
        if (cab.status === 'error') return 'Stream failed · cycle power'
        return cab.status === 'playing' ? 'On air' : 'Tuning…'
      }
      scope.downloadRadio = function () {
        var url = 'https://github.com/MadMerick01/BeamNG-Worldwide-Trucking-Career-Dangerous-Contracts/releases/latest/download/TruckingRadio.exe'
        call('if openWebBrowser then openWebBrowser("' + url + '") end setClipboard("' + url + '")')
        scope.hud.radioLinkCopied = true
        if (!scope.data.radio.cab) scope.controlCabRadio('enable')
      }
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
      scope.tourStay = {}
      scope.tourTravel = function () {
        var t = scope.data.tour
        if (!t || t.problem || t.booking || ['start', 'resume', 'board'].indexOf(t.action) < 0) return
        if (t.action === 'start' && !scope.tourOffer.confirm) return
        scope.tourOffer.confirm = false
        core("tourTravel('" + t.action + "')")
      }
      scope.tourGps = function () { if (scope.data.tour && scope.data.tour.marker) core('tourGps()') }
      // Loot drops (lootDrops.lua): the card's GPS, Fit and ✕, and closing the note left once a drop ends.
      scope.toggleLoot = function () {
        var offer = scope.data.loot
        if (offer && !offer.gone && !offer.arrived) core('toggleLoot()')
      }
      scope.lootGps = function () { if (scope.data.loot && scope.data.loot.at) core('lootGps()') }
      scope.lootFit = function (p) { if (p && !p.fitted && !p.problem && typeof p.n === 'number') core('lootFit(' + p.n + ')') }
      scope.closeLoot = function () { if (scope.data.loot) core(scope.data.loot.gone ? 'dismissLootNote()' : 'closeLoot()') }
      scope.buyLicence = function () { if (scope.data.licence && scope.data.licence.canBuy) core('buyLicence()') }
      scope.closeLicenceCongrats = function () { if (scope.data.licence && scope.data.licence.congrats) core('closeLicenceCongrats()') }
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
        var selected = d.installed ? (d.choice || d.installed.id) : scope.depotSelection.id || d.defaultLayout
        return (d.layouts || []).find(function (layout) { return layout.id === selected }) || d.installed
      }
      scope.selectDepotLayout = function (id) {
        var d = scope.data.home && scope.data.home.physical
        if (!d || d.preview && d.preview.clearing || !(d.layouts || []).some(function (layout) { return layout.id === id })) return
        scope.depotSelection.id = id
        if (d.preview) scope.depotCommand('layout')
      }
      scope.redevelopDepot = function (id, confirm) {
        var physical = scope.data.home.physical
        if (physical && physical.placed && !physical.changing && /^[a-z]+$/.test(id) &&
            physical.layouts.some(function (d) { return d.id === id })) core("depotCommand('" + (confirm && physical.choice === id ? 'approve:' : 'replace:') + id + "')")
      }
      scope.depotTools = { fine: false }
      scope.cameraTools = [
        ['angle','Tilt / top down','\u25e9'],['orbitLeft','Orbit left','\u21b6'],['panN','Pan north','\u2191'],['orbitRight','Orbit right','\u21b7'],['zoomIn','Zoom in','+'],
        ['centre','Recenter','\u2299'],['panW','Pan west','\u2190'],['panS','Pan south','\u2193'],['panE','Pan east','\u2192'],['zoomOut','Zoom out','\u2212']
      ]
      scope.siteTools = [
        ['turnLeft','Rotate left','\u21b6'],['left','Move left','\u2190'],['forward','Move forward','\u2191'],['right','Move right','\u2192'],['turnRight','Rotate right','\u21b7'],['back','Move back','\u2193']
      ]
      scope.depotTint = function (p) {
        if (!p || p.state === 'pending' || p.clearing) return '#92c9ff'
        return p.state === 'invalid' ? '#ff908b' : p.adjusted ? '#ffd166' : '#83e7b0'
      }
      scope.moveSite = function (action) { scope.depotCommand(action + (scope.depotTools.fine ? '' : 'Large')) }
      var heldTool, dragEnd
      scope.stopDepotHold = function () { heldTool = null }
      scope.holdDepot = function (action, event, site) {
        if (event.button !== 0 || action === 'angle' || action === 'centre') return
        var token = heldTool = {}
        function repeat () {
          if (heldTool !== token || disposed || !placingDepot(scope.data)) return
          if (site) scope.moveSite(action)
          else scope.depotCommand(action)
          setTimeout(repeat, 155)
        }
        setTimeout(repeat, 400)
      }
      scope.dragDepot = function (event) {
        if (!placementPanel || event.button !== 0) return
        if (dragEnd) dragEnd()
        var box = placementPanel.getBoundingClientRect()
        var dx = event.clientX - box.left, dy = event.clientY - box.top
        function move (e) {
          placementPanel.style.right = 'auto'
          placementPanel.style.left = Math.max(0, Math.min(window.innerWidth - box.width, e.clientX - dx)) + 'px'
          placementPanel.style.top = Math.max(0, Math.min(window.innerHeight - box.height, e.clientY - dy)) + 'px'
        }
        dragEnd = function () {
          document.removeEventListener('mousemove', move)
          document.removeEventListener('mouseup', dragEnd)
          dragEnd = null
        }
        document.addEventListener('mousemove', move)
        document.addEventListener('mouseup', dragEnd)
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
        if (/^(rebuildDriveway|relocate|angle|centre|orbitLeft|orbitRight|zoomIn|zoomOut|panN|panS|panE|panW|forwardLarge|backLarge|leftLarge|rightLarge|withdraw|socket|navigate|confirm|cancel|fix|resume|nearer|farther|forward|back|left|right|turnLeft|turnRight|turnLeftLarge|turnRightLarge)$/.test(action)) {
          core("depotCommand('" + action + "')")
        }
      }
      scope.facilityFuel = function (action) {
        var stock = scope.data.home.physical.fuel
        if (stock && /^(diesel|gasoline)$/.test(action) && Number.isInteger(stock.revision)) {
          core("facilityFuel('" + action + "'," + stock.revision + ")")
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
      scope.openUsedCars = function (open) {
        scope.cancelPay()
        core('openUsedCars(' + (open ? 'true' : 'false') + ')')
      }
      scope.usedLotUpgrade = function () {
        var lot = scope.data.usedCars
        var licence = scope.data.licence
        return !!(licence && licence.next && lot && Array.isArray(lot.offers) && lot.offers.some(function (offer) {
          return !offer.sold && offer.licence && offer.licence.over
        }))
      }
      scope.buyUsedCar = function (offer) {
        if (offer && offer.allowed && [1, 2, 3, 4, 5, 6, 7, 8, 9].indexOf(offer.slot) >= 0) core('buyUsedCar(' + offer.slot + ')')
      }
      // Car yard: every base car by licence class; a car is picked by its place in the yard's list.
      scope.openTrailerYard = function () {
        if (scope.data.garageLocked) return
        scope.cancelPay()
        scope.trailerLimit = 10
        core('openTrailerYard()')
      }
      // Aircraft yard: our own aircraft, and the Pilot licence they need.
      scope.openAircraftYard = function () {
        if (scope.data.garageLocked) return
        scope.cancelPay()
        core('openAircraftYard()')
      }
      scope.buyAircraft = function (craft) {
        var yard = scope.data.carYard
        if (yard && yard.aircraftYard && craft && craft.allowed && Number.isInteger(craft.index) && craft.index >= 1 && craft.index <= 99) {
          core('buyAircraft(' + craft.index + ')')
        }
      }
      scope.buyPilotLicence = function () {
        var pilot = scope.data.carYard && scope.data.carYard.pilot
        if (pilot && pilot.canBuy) core('buyPilotLicence()')
      }
      scope.moreYardTrailers = function () { scope.trailerLimit += 10 }
      scope.reviewYardTrailer = function (index) {
        var yard = scope.data.carYard
        if (yard && yard.trailerYard && !yard.problem && Number.isInteger(index) && index > 0 && yard.trailers[index - 1]) {
          core('reviewYardTrailer(' + index + ')')
        }
      }
      scope.openCarYard = function (open) {
        if (open && scope.data.garageLocked) return
        scope.cancelPay()
        core('openCarYard(' + (open ? 'true' : 'false') + ')')
      }
      scope.buyYardCar = function (car) {
        var i = car && Number(car.index)
        if (car && car.allowed && i >= 1 && i <= 999 && i === Math.floor(i)) core('buyYardCar(' + i + ')')
      }
      // Dealerships: one is open at a time; it starts on the cheapest lot of the licence held.
      scope.yardPick = null
      scope.pickDealer = function (d) { scope.cancelPay(); if (d) scope.yardPick = d.id }
      scope.yardDealer = function (yard) {
        var list = (yard && yard.dealers) || []
        var i
        for (i = 0; i < list.length; i++) if (list[i].id === scope.yardPick) return list[i]
        for (i = 0; i < list.length; i++) if (list[i].mine) return list[i]
        return list[0] || null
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
      // A hitched trailer with no room for cargo: no Cargo Load boxes (or tank) fitted yet.
      // The Garage tab is a workshop: the tool board beside the truck in the service bay opens one drawer at a time
      // (Repair, Fuel, Tow, Recover rig, Licence). A drawer the player needs, like a repair owed, opens by itself.
      scope.gTool = function (id) { kept.garageTool = kept.garageTool === id ? null : id }
      scope.gToolOpen = function (id, needed) { return !!needed || kept.garageTool === id }
      // A bill waiting to be paid: it is pinned in the service bay as a workshop invoice.
      scope.garageBill = function (d) {
        return !!(d && (d.carChange || d.partsChange || (d.trailer && d.trailer.bill) || d.trailerPartsChange))
      }
      scope.carHurt = function (d) { return !!(d && ((d.car && d.car.repair > 0) || d.repairOwed > 0)) }
      // The Condition gauge: how much of the car's worth the repair would cost, as a bar from full (no damage) down.
      scope.carCondition = function (d) {
        var car = d && d.car
        if (!car || !(car.repair > 0)) return 1
        if (!(car.value > 0)) return 0
        return Math.max(0.03, Math.min(1, 1 - car.repair / car.value))
      }
      scope.fuelShare = function (d) {
        var f = d && d.fuel
        return f && f.capacity > 0 ? Math.max(0, Math.min(1, f.litres / f.capacity)) : 0
      }
      scope.trailerEmpty = function (d) {
        var t = d && d.trailer && d.trailer.owned
        return !!(t && t.out && t.hitched && t.space && !(t.space.slots > 0) && !(t.space.litres > 0))
      }
      // Fit cargo boxes: Lua puts the player in the trailer and opens the parts menu for it, as pressing Tab to the
      // trailer would, and puts them back in the truck when the menu closes.
      scope.openTrailerParts = function () {
        if (scope.data.garageLocked) return
        core('trailerPartsMenu()')
      }
      scope.openPartsMenu = function () {
        if (scope.data.garageLocked) return
        if (scope.data.policy) return core('openRepairCheckedParts()')
        // Lua notes the camera first, so it can put the player back on it when the menu closes.
        core('partsMenuOpening()')
        call("if core_vehicles and core_vehicles.openPartsSelectorUI then core_vehicles.openPartsSelectorUI() " +
          "elseif guihooks then guihooks.trigger('ChangeState', {state = 'menu.vehicleconfig.parts'}) end")
      }
      // The first press asks Lua to confirm; the second wipes the save.
      scope.newGame = function () { if (scope.data.newGameAllowed) core('newGame()') }
      scope.cancelNewGame = function () { if (scope.data && scope.data.newGameArmed) core('cancelNewGame()') }
      // Backups on the start page: the first press on one asks Lua to confirm, the second restores it.
      scope.restoreBackup = function (id) {
        if (typeof id === 'string' && /^backup-\d+$/.test(id)) core('restoreBackup("' + id + '")')
      }
      scope.cancelRestore = function () { if (scope.data && scope.data.restoreArmed) core('cancelRestore()') }
      var BACKUP_WHY = { session: 'Start of a session', timed: 'During play', new_game: 'Before New game',
        restore: 'Before a restore', server: 'Before the server\'s career' }
      scope.backupWhy = function (b) { return (b && BACKUP_WHY[b.why]) || 'Backup' }
      scope.backupWhen = function (b) {
        if (!b || typeof b.at !== 'number' || !isFinite(b.at)) return ''
        var when = new Date(b.at * 1000)
        return isNaN(when.getTime()) ? '' : when.toLocaleString([], { dateStyle: 'medium', timeStyle: 'short' })
      }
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
      // Respawn my truck at base: the saved spot won't come back (a depot that never loads), so start at the base instead.
      scope.rescueAtBase = function () {
        if (!scope.data || !scope.data.rescueAllowed) return
        if (scope.intro.open) scope.closeIntro()
        core('rescueAtBase()')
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
      // The addresses of the mod's own pages, for when the browser did not open by itself. The game hands out the
      // browser window's address at a tab (http://127.0.0.1:<port>/window/<tab>); the page's own address works too.
      // Only this computer's pages are copied, so nothing else can reach the game's Lua.
      var copyLocalPage = function (url, tab, page) {
        if (typeof url !== 'string') return
        var m = /^http:\/\/127\.0\.0\.1:\d+(\/[A-Za-z0-9_\/-]*)$/.exec(url)
        if (m && (m[1] === '/window/' + tab || m[1] === page)) call('setClipboard("' + url + '")')
      }
      scope.copyStreetView = function () {
        copyLocalPage(scope.data && scope.data.streetView && scope.data.streetView.url, 'street-view', '/')
      }
      scope.copyBaseMap = function () {
        copyLocalPage(scope.data && scope.data.baseMap && scope.data.baseMap.url, 'base-map', '/bases')
      }
      scope.copyNavigation = function () {
        copyLocalPage(scope.data && scope.data.navigation && scope.data.navigation.url, 'stickman_gps', '/navigation/')
      }
      scope.copyTrackMaker = function () {
        var b = scope.data && scope.data.trials && scope.data.trials.builder
        copyLocalPage(b && b.mapUrl, 'track-maker', '/track-maker')
      }
      scope.copyRadio = function () {
        copyLocalPage(scope.data && scope.data.radio && scope.data.radio.url, 'radio', '/radio')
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
      scope.$on('EarthFreightRhinoThrust', function (event, data) {
        if (disposed || !data) return
        playThrust(data.which, data.held === true)
      })
      // Flying the Waler or the Jahash: the flight mode and the keys that change it, on the dash the whole time. The aircraft
      // tells it twice a second. It goes when you change vehicle; a last word from the one you left is not listened to.
      var FLIGHT = {
        assisted: ['Assisted', 'Press N for Simulation, Shift+N for Realistic'],
        realistic: ['Realistic', 'Press N for Assisted'],
        simulation: ['Simulation', 'Press N for Assisted, Shift+N for Realistic'],
        // The rocket has two.
        steady: ['Assisted', 'Press N to fly by hand'],
        hands: ['By hand', 'Press N for Assisted']
      }
      var leftAt = -Infinity
      scope.flightMode = { craft: '', name: '', keys: '', height: '', way: '', guide: null, saved: false }
      scope.$on('EarthFreightFlightMode', function (event, told) {
        var is = told && FLIGHT[told.mode], shown = scope.flightMode
        if (!is || Date.now() - leftAt < 400) return
        // The rocket also tells how high it is and which way it is going.
        var height = told.height || '', way = told.way || '', guide = told.guide || null, saved = told.saved === true
        if (shown.name === is[0] && shown.craft === told.craft && shown.height === height && shown.way === way &&
          shown.saved === saved && angular.equals(shown.guide, guide)) return
        scope.$evalAsync(function () { shown.craft = told.craft; shown.name = is[0]; shown.keys = is[1]; shown.height = height; shown.way = way; shown.guide = guide; shown.saved = saved })
      })
      scope.$on('VehicleFocusChanged', function () {
        leftAt = Date.now()
        scope.$evalAsync(function () { scope.flightMode.name = '' })
      })
      scope.$on('EarthFreightManualSave', function (event, status) {
        if (status && status.state === 'saved') cabCue('saved')
        if (status && (status.state === 'failed' || status.state === 'blocked')) cabCue('declined')
        scope.$evalAsync(function () { scope.data.manualSaveStatus = status })
      })
      scope.$on('EarthFreightState', function (event, data) {
        if (disposed || !data || typeof data.state !== 'string') return
        lastMessage = Date.now()
        scope.$evalAsync(function () {
          if (disposed) return
          // Compared with the last state any app saw, so a rebuilt app does not reopen a tab.
          var curtainWas = scope.curtain(kept.last), curtainShown = scope.curtain(scope.data)
          follow(kept.last || {}, data)
          syncRhinoHum(data)
          syncFreightPanel(data)
          syncDistance(data)
          kept.last = data
          scope.data = data
          var previousQuote = repair.quote
          syncRepair(data.policy)
          // The native shortcut and trial handler can also deliver a quote.
          if (repair.quote && !previousQuote && !repair.open && !repair.sent) scope.openRepair()
          var prompt = data.policy && data.policy.partsPrompt
          if (prompt && prompt !== kept.partsPrompt) scope.openRepair()
          kept.partsPrompt = prompt
          var review = data.policy && data.policy.notice
          if (!review) { kept.reviewId = null; if (!data.policy || !data.policy.illegal) scope.reviewOpen = false }
          else if (data.arrived && !placingDepot(data) && kept.reviewId !== (review.id || 'legacy')) {
            kept.reviewId = review.id || 'legacy'
            scope.closeDesk()
            scope.reviewOpen = true
          }
          if (scope.awaitingAbandon && data.policy && !data.abandonAllowed && !data.load && !data.policy.job) {
            scope.awaitingAbandon = false
            selectVehicle()
          }
          // Remember prior setup even if the player later turns off the dash controls.
          if (data.radio && data.radio.cab && !scope.hud.radioInviteHidden) scope.dismissRadioInvite()
          // The curtain going up starts the title music; lifting fades it out, unless the start page carries on with it.
          if (scope.curtain(data) !== curtainWas || scope.curtain(data) !== curtainShown) syncMusic(true)
          if (!placingDepot(data)) { scope.stopDepotHold(); if (dragEnd) dragEnd() }
          if (data.home && data.home.physical && data.home.physical.preview && data.home.physical.preview.aerial &&
              (!scope.lastConstruction || Date.now() - scope.lastConstruction > 1000)) {
            scope.lastConstruction = Date.now()
            core("depotCommand('heartbeat')")
          }
          if (data.measurements) kept.units = data.measurements.distance === 'mi' ? 'mi' : 'km'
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
        // Whatever closed the start page or the curtain, the music never outlasts it by more than a moment.
        if (!wantMusic()) syncMusic(true)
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
        // First, so nothing below can leave it playing. A newer HUD already in charge keeps its music.
        if (title.owner === me) { title.owner = null; if (title.audio) stopMusic() }
        if (freightPanel) core("setFreightPanel('')")
        if (scope.data.home && scope.data.home.physical && scope.data.home.physical.preview) core("depotCommand('cancel')")
        scope.stopDepotHold()
        if (dragEnd) dragEnd()
        if (rhinoHum) { try { rhinoHum.pause() } catch (e) {} }
        stopThrust(rhinoThrust.up, false); stopThrust(rhinoThrust.down, false)
        disposed = true
        if (cabPage && cabPage.removeEventListener) cabPage.removeEventListener('click', cabClick, true)
        fitBox(false)
        if (startPage && startPage.parentNode) startPage.parentNode.removeChild(startPage)
        if (curtainPage && curtainPage.parentNode) curtainPage.parentNode.removeChild(curtainPage)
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

// The jobs map (MadMerick, 18 Dec: "an overall perspective of their location without going to the big map"; 19 Dec: "the
// map should be bigger, more square"). It is the Town page under Any, Short, Medium and Long. You are the white arrow in
// the middle and each job a pin with its pay; the map zooms to fit the jobs shown, so each distance zooms it too. A pin
// picks its job and the job's card opens under the map; the job picked has a gold ring. Under it, BeamNG.Earth's satellite tiles where Earth
// has them: the game's UI can't fetch from the internet, so Earth's server saves each tile in the game's temp folder
// for its own big map and this map shows those files (earthAdapter.mapTiles). Without them it stays a dark map.
// The jobs map, below, is a directive of its own. When the game loads this file after its UI has started, as when you
// join a server mid-game, only the HUD's own directive (app.json) is taken up and the map's is not: the page then had
// no map at all (MadMerick, 19 Dec: "why this guy has no map"). So when the map's directive is missing the HUD builds
// each map itself, from the same template and link, on every .ef-jobsmap place in the page.
var jobsMapMade = null
function jobsMapDefinition() { return jobsMapMade || (jobsMapMade = jobsMapFactory()) }
function mountJobsMaps(scope, element, $compile, $injector) {
  if (!$compile || !$injector || !$injector.has || $injector.has('earthFreightJobsMapDirective')) return
  // The whole page: Dispatch is moved out of the HUD's own element to sit over the screen.
  var page = element && element[0] && element[0].ownerDocument, mounted = []
  var root = page && page.documentElement
  if (!root || !root.querySelectorAll) return
  var mount = function () {
    mounted = mounted.filter(function (m) {
      if (root.contains(m.host)) return true
      m.scope.$destroy()
      return false
    })
    var hosts = root.querySelectorAll('.ef-jobsmap')
    for (var i = 0; i < hosts.length; i++) {
      var host = hosts[i]
      if (host.efMapMounted) continue
      host.efMapMounted = true
      if (host.classList) host.classList.add('ef-jobsmap-on')
      var def = host.classList && host.classList.contains("ef-tourmap") ? tourMapDefinition() : jobsMapDefinition(), child = scope.$new()
      host.innerHTML = def.template
      $compile(host.childNodes)(child)
      def.link(child, [host])
      mounted.push({ host: host, scope: child })
    }
  }
  var pending = false
  // Checked on every digest: a new place for a map (ng-if made it), or a map whose place has gone.
  scope.$watch(function () {
    var need = root.querySelector('.ef-jobsmap:not(.ef-jobsmap-on)') || mounted.some(function (m) { return !root.contains(m.host) })
    if (need && !pending) {
      pending = true
      setTimeout(function () { pending = false; mount(); scope.$evalAsync(function () {}) }, 0)
    }
    return mounted.length
  })
  scope.$on('$destroy', function () { mounted.forEach(function (m) { m.scope.$destroy() }); mounted = [] })
}

angular.module('beamng.apps').directive('earthFreightJobsMap', [jobsMapDefinition])
angular.module('beamng.apps').directive('earthFreightTourMap', [tourMapDefinition])
function tourMapDefinition() {
  return { restrict: 'A', scope: true, link: jobsMapDefinition().link,
    template: '<div><canvas aria-label="World Tour route and checkpoint progress" style="display:block;width:100%;height:auto;aspect-ratio:2.25;border-radius:6px;"></canvas>' +
      '<div style="display:flex;align-items:center;gap:12px;flex-wrap:wrap;margin-top:8px;font-size:13px;">' +
      '<b ng-if="data.tour.done" style="color:#56e5ac">● Completed</b><b ng-if="!data.tour.complete" style="color:#ffce44">◎ {{data.tour.done ? &quot;Next&quot; : &quot;Start&quot;}}</b><span>● Upcoming</span><span>┄ By sea</span><span ng-if="data.tour.leg > 0">● Best progress</span>' +
      '<button type="button" style="margin-left:auto" ng-click="toggleLeg()" data-ef-cab="tap">{{focusLeg ? &quot;Show world&quot; : &quot;Zoom to leg&quot;}}</button></div></div>' }
}
function jobsMapFactory() {
  var TILE = 256
  var MAX_Z = 17, MIN_Z = 3
  // What it remembers between rebuilds of the HUD: tiles already there, and the zoom the +/- buttons set.
  var kept = { ready: {}, dir: null, zoom: 0, zoomFor: null, images: {} }
  // Web Mercator: world pixels at zoom z.
  function project(lat, lon, z) {
    var n = TILE * Math.pow(2, z), s = Math.sin(lat * Math.PI / 180)
    s = Math.max(-0.9999, Math.min(0.9999, s))
    return { x: (lon + 180) / 360 * n, y: (0.5 - Math.log((1 + s) / (1 - s)) / (4 * Math.PI)) * n }
  }
  function valid(p) {
    return p && typeof p.latitude === 'number' && typeof p.longitude === 'number' && isFinite(p.latitude) && isFinite(p.longitude)
  }
  function metresBetween(a, b) {
    var r = Math.PI / 180, dLat = (b.latitude - a.latitude) * r, dLon = (b.longitude - a.longitude) * r
    var h = Math.pow(Math.sin(dLat / 2), 2) + Math.cos(a.latitude * r) * Math.cos(b.latitude * r) * Math.pow(Math.sin(dLon / 2), 2)
    return 2 * 6371008.8 * Math.atan2(Math.sqrt(h), Math.sqrt(Math.max(0, 1 - h)))
  }
  // The view: centred on the player (else the board's town), zoomed so every pin fits, east-west across the map's
  // width and north-south across its height, with room for the labels.
  function view(centre, pins, w, h, zoomBy) {
    var cosLat = Math.cos(centre.latitude * Math.PI / 180)
    var roomX = Math.max(40, w / 2 - 70), roomY = Math.max(30, h / 2 - 28)
    var metresPerPixel = 1500 / Math.max(40, Math.min(w, h) / 2 - 30)
    pins.forEach(function (p) {
      var east = Math.abs(p.at.longitude - centre.longitude) * 111320 * cosLat
      var north = Math.abs(p.at.latitude - centre.latitude) * 110574
      metresPerPixel = Math.max(metresPerPixel, east / roomX, north / roomY)
    })
    var z = Math.log(156543.034 * Math.cos(centre.latitude * Math.PI / 180) / metresPerPixel) / Math.LN2 + (zoomBy || 0)
    z = Math.max(MIN_Z, Math.min(MAX_Z, z))
    var zi = Math.floor(z), scale = Math.pow(2, z - zi), c = project(centre.latitude, centre.longitude, zi)
    return {
      z: z, zi: zi, scale: scale, c: c, w: w, h: h,
      metresPerPixel: 156543.034 * Math.cos(centre.latitude * Math.PI / 180) / Math.pow(2, z),
      at: function (p) { var q = project(p.latitude, p.longitude, zi); return { x: w / 2 + (q.x - c.x) * scale, y: h / 2 + (q.y - c.y) * scale } }
    }
  }
  // Keep the jobs at their normal scale. Clip the guide to the map edge,
  // leaving space above for the zoom buttons and below for attribution.
  function tourGuide(v, tour) {
    if (!tour || !valid(tour.marker)) return null
    var q = v.at(tour.marker), x = v.w / 2, y = v.h / 2
    var dx = q.x - x, dy = q.y - y
    var world = TILE * Math.pow(2, v.z)
    dx -= Math.round(dx / world) * world
    var factor = Math.max(1, Math.abs(dx) / Math.max(1, x - 17),
      Math.abs(dy) / Math.max(1, y - (dy < 0 ? 50 : 30)))
    return { x: x + dx / factor, y: y + dy / factor, edge: factor > 1, angle: Math.atan2(dy, dx) }
  }
  // The overview wraps in the Pacific. In leg view, centre the shortest
  // crossing even when the two endpoints straddle the date line.
  function tourView(t, w, h, focus) {
    var stops = t.stops, end = Math.max(1, Math.min(t.done, stops.length - 1))
    var centre = project(6, 22, 0), span = w
    function wrap(x) { return x - Math.round(x / TILE) * TILE }
    function point(s) { return project(s.latitude, s.longitude, 0) }
    if (focus) {
      var a = point(stops[end - 1]), b = point(stops[end])
      var dx = wrap(b.x - a.x), dy = b.y - a.y
      centre = { x: a.x + dx / 2, y: a.y + dy / 2 }
      span = Math.max(w, Math.min(w * 0.65 / Math.max(0.001, Math.abs(dx)), h * 0.6 / Math.max(0.001, Math.abs(dy))) * TILE)
    }
    var zi = Math.min(14, Math.max(3, Math.floor(Math.log(span / TILE) / Math.LN2)))
    var mult = Math.pow(2, zi)
    return { w: w, h: h, zi: zi, scale: span / (TILE * mult), span: span,
      c: { x: centre.x * mult, y: centre.y * mult },
      at: function (s) {
        var q = point(s)
        return { x: w / 2 + wrap(q.x - centre.x) * span / TILE, y: h / 2 + (q.y - centre.y) * span / TILE }
      } }
  }
  function tourLegs(t, v) {
    return t.stops.slice(1).map(function (stop, i) {
      var a = v.at(t.stops[i]), b = v.at(stop)
      b.x -= Math.round((b.x - a.x) / v.span) * v.span
      return { a: a, b: b, sea: stop.sea, status: i + 1 < t.done ? 'done' : i + 1 === t.done ? 'active' : 'ahead' }
    })
  }
  // The tiles a view covers, nearest the middle first.
  function tilesFor(v) {
    var out = [], n = Math.pow(2, v.zi)
    var x0 = Math.floor((v.c.x - v.w / 2 / v.scale) / TILE), x1 = Math.floor((v.c.x + v.w / 2 / v.scale) / TILE)
    var y0 = Math.max(0, Math.floor((v.c.y - v.h / 2 / v.scale) / TILE)), y1 = Math.min(n - 1, Math.floor((v.c.y + v.h / 2 / v.scale) / TILE))
    for (var x = x0; x <= x1; x++) {
      for (var y = y0; y <= y1; y++) out.push({ z: v.zi, x: ((x % n) + n) % n, sx: x, y: y })
    }
    var cx = v.c.x / TILE - 0.5, cy = v.c.y / TILE - 0.5
    out.sort(function (a, b) { return Math.hypot(a.sx - cx, a.y - cy) - Math.hypot(b.sx - cx, b.y - cy) })
    return out
  }
  // A ring distance in metres that reads well (1, 2 or 5 of a power of ten), about two thirds of the way out.
  function ringMetres(v) {
    var want = Math.min(v.w, v.h) / 2 * 0.66 * v.metresPerPixel
    var p = Math.pow(10, Math.floor(Math.log(want) / Math.LN10)), best = p
    ;[1, 2, 5, 10].forEach(function (m) { if (m * p <= want) best = m * p })
    return best
  }
  // Jobs to the same place share one pin (a town often has two or three jobs to the same neighbour): the ones the car
  // can take first, best pay first.
  function groupPins(jobs) {
    var groups = [], byKey = {}
    jobs.forEach(function (j) {
      var key = j.at.latitude.toFixed(4) + ',' + j.at.longitude.toFixed(4) + (j.drop ? 'd' : '')
      var g = byKey[key]
      if (!g) { g = byKey[key] = { at: j.at, jobs: [] }; groups.push(g) }
      g.jobs.push(j)
    })
    groups.forEach(function (g) {
      g.jobs.sort(function (a, b) { return ((b.units > 0) ? 1 : 0) - ((a.units > 0) ? 1 : 0) || (b.pay || 0) - (a.pay || 0) })
    })
    return groups
  }
  // The job a click on a pin picks: its best, or, when one of its jobs is picked already, the next one.
  function nextJob(group, isOpen) {
    var can = group.jobs.filter(function (j) { return j.units > 0 })
    if (!can.length) return null
    for (var i = 0; i < can.length; i++) if (isOpen(can[i].id)) return can[(i + 1) % can.length]
    return can[0]
  }
  // Whether the GPS's road route (points as [lat, lon]) goes to this job: it ends near the job's place. The GPS goes to
  // the town's pickup point or the business's door, so near is within 3 km, or a tenth of the way for a long job.
  function routeFits(route, job, from) {
    if (!route || !Array.isArray(route.points) || route.points.length < 2 || !job || !valid(job.at)) return false
    var last = route.points[route.points.length - 1]
    if (!Array.isArray(last) || typeof last[0] !== 'number' || typeof last[1] !== 'number') return false
    var far = from && valid(from) ? metresBetween(from, job.at) : 0
    return metresBetween({ latitude: last[0], longitude: last[1] }, job.at) <= Math.max(3000, far / 10)
  }
  // Where each pin's label goes: to the right, left, below or above, the first spot clear of the others.
  function placeLabels(items, w, h, reserved) {
    var taken = (reserved || []).slice()
    var clear = function (r) {
      if (r.x < 2 || r.y < 2 || r.x + r.w > w - 2 || r.y + r.h > h - 2) return false
      for (var i = 0; i < taken.length; i++) {
        var t = taken[i]
        if (r.x < t.x + t.w && t.x < r.x + r.w && r.y < t.y + t.h && t.y < r.y + r.h) return false
      }
      return true
    }
    items.forEach(function (it) { taken.push({ x: it.x - 9, y: it.y - 9, w: 18, h: 18 }) })
    items.forEach(function (it) {
      var lw = it.labelWidth, lh = 34
      var spots = [{ x: it.x + 12, y: it.y - lh / 2 }, { x: it.x - 12 - lw, y: it.y - lh / 2 },
        { x: it.x - lw / 2, y: it.y + 12 }, { x: it.x - lw / 2, y: it.y - 12 - lh }]
      it.label = null
      for (var i = 0; i < spots.length; i++) {
        var r = { x: spots[i].x, y: spots[i].y, w: lw, h: lh }
        if (clear(r)) { it.label = r; taken.push(r); return }
      }
    })
    return items
  }

  return {
    restrict: 'A',
    scope: true,
    // Square, as wide as the page allows but never taller than about two thirds of the screen. Full screen, it fills the
    // page's width and as much of its height as leaves room for the filters and the job's card.
    template: '<div style="position:relative;width:100%;max-width:560px;max-width:min(560px, 62vh);margin:6px auto;border:1px solid #2c4252;border-radius:6px;overflow:hidden;background:#0f1a1f;" ng-style="mapBig() ? {maxWidth: \'none\', height: mapHasCard(data) ? \'calc(96vh - 380px)\' : \'calc(96vh - 230px)\', minHeight: \'300px\'} : {}">' +
      '<div ng-if="!mapBig()" style="padding-top:100%;"></div>' +
      '<canvas style="position:absolute;inset:0;width:100%;height:100%;cursor:pointer;" aria-label="Map of the jobs: click a pin to pick its job"></canvas>' +
      '<div style="position:absolute;top:6px;right:6px;display:flex;gap:4px;">' +
      '<button type="button" ng-click="mapZoom(1)" data-ef-cab="dial" title="Zoom in" aria-label="Zoom the map in" style="padding:0 8px;font-weight:bold;">+</button>' +
      '<button type="button" ng-click="mapZoom(-1)" data-ef-cab="dial" title="Zoom out" aria-label="Zoom the map out" style="padding:0 8px;font-weight:bold;">&minus;</button>' +
      '<button type="button" ng-if="mapZoomed()" ng-click="mapZoom(0)" data-ef-cab="dial" title="Back to fit every job" style="padding:0 8px;">Fit</button>' +
      '<button type="button" ng-if="toggleMapBig" ng-click="toggleMapBig()" data-ef-cab="tap" aria-pressed="{{mapBig()}}" title="{{mapBig() ? \'Back to the normal size\' : \'Make the map fill the screen\'}}" style="padding:0 8px;font-weight:bold;">{{mapBig() ? \'&#8690; Smaller\' : \'&#8689; Full screen\'}}</button></div>' +
      '</div>',
    math: { tourView: tourView, tourLegs: tourLegs, tourGuide: tourGuide, routeFits: routeFits, project: project, view: view, groupPins: groupPins, nextJob: nextJob, tilesFor: tilesFor, ringMetres: ringMetres, placeLabels: placeLabels, metresBetween: metresBetween, kept: kept },
    link: function (scope, element) {
      'use strict'
      var root = element[0] && element[0].firstChild && element[0].firstChild.nodeType === 1 ? element[0].firstChild : element[0]
      var canvas = root && root.querySelector && root.querySelector('canvas')
      var ctx = canvas && canvas.getContext ? canvas.getContext('2d') : null
      var disposed = false, hits = [], lastTiles = [], asking = false, askedAt = 0
      var town = function () { return scope.data && scope.data.town }
      // The pins: the jobs on the board with a place on the map, as the list below shows them (its kind filter too).
      var pins = function () {
        var t = town(), jobs = t && Array.isArray(t.jobs) ? t.jobs : []
        return jobs.filter(function (j) {
          return j && valid(j.at) && scope.showKind(j.contract ? 'dangerous' : 'freight')
        })
      }
      // Before the jobs board opens there are no jobs yet (a town deals them when you stop at its pickup point), so
      // the map shows where to go instead: the pickup point, the fuel depot and the Nearby towns and businesses. A
      // click on one sets the GPS to it, as its GPS button does.
      // Every Nearby row (towns and businesses alike) gets a pin, so the map shows all the pickups around you.
      var NEARBY_PINS = 12
      var places = function () {
        var d = scope.data || {}, t = town(), out = []
        if (t && t.pickup && valid(t.pickup.at)) {
          out.push({ key: 'pickup', at: t.pickup.at, name: 'Pickup point', sub: scope.dist(t.pickup.distanceMetres), color: '#9ccbe8',
            picked: !!t.pickup.gps, big: true, go: function () { scope.gpsToPickup() } })
        }
        var f = d.fuelRuns
        if (f && f.hub && valid(f.spot) && !f.atDepot) {
          out.push({ key: 'depot', at: f.spot, name: 'Fuel depot', sub: scope.dist(f.distanceMetres), color: '#f2994a',
            picked: !!f.gps, go: function () { scope.gpsToDepot() } })
        }
        // On a job: the drop-off, and a loot drop (lootDrops.lua) when the locals have left one, in its beam colour.
        var me = you()
        if (d.load && valid(d.load.destination)) {
          out.push({ key: 'dropoff', at: d.load.destination, name: 'Drop-off', sub: me ? scope.dist(metresBetween(me, d.load.destination)) : '',
            color: '#6fcf97', big: true, go: function () { scope.gpsToDelivery() } })
        }
        if (d.loot && valid(d.loot.at)) {
          out.push({ key: 'loot' + d.loot.at.latitude.toFixed(4) + ',' + d.loot.at.longitude.toFixed(4), at: d.loot.at, name: d.loot.title || 'Loot drop',
            sub: scope.dist(d.loot.distanceMetres), color: d.loot.color || '#4d99ff', big: true, go: function () { scope.lootGps() } })
        }
        if (d.load && !t) return out
        ;(Array.isArray(d.nearbyRows) ? d.nearbyRows : []).slice(0, NEARBY_PINS).forEach(function (p) {
          var at = { latitude: p.latitude, longitude: p.longitude }
          if (!p || !valid(at) || (t && p.id === t.id)) return
          var business = p.type === 'business'
          out.push({ key: 'n' + p.id, at: at, name: p.name, sub: scope.dist(p.distanceMetres), color: business ? '#56ccf2' : '#e6ecea',
            picked: !!p.gps, go: function () { if (business) scope.gpsToFreightCatalog(p.id); else scope.gpsToTown(p.id) } })
        })
        return out
      }
      // Out of town there is no board: the map is Nearby's, centred on the player (data.nearbyMe).
      var you = function () {
        var t = town(), d = scope.data || {}
        if (t) return valid(t.me) ? t.me : null
        return valid(d.nearbyMe) ? d.nearbyMe : null
      }
      var centre = function () {
        var t = town()
        if (you()) return you()
        if (t && valid(t.at)) return t.at
        return null
      }
      var signature = function () {
        var t = town(), y = you()
        if (!t && !y) return ''
        var me = y ? y.latitude.toFixed(4) + ',' + y.longitude.toFixed(4) + ',' + Math.round(y.heading || 0) : ''
        return JSON.stringify(t && scope.data.tour && scope.data.tour.marker) + '#' + pins().map(function (j) { return j.id + ':' + (j.units > 0 ? j.pay : 0) }).join('|') + '#' +
          places().map(function (p) { return p.key + (p.picked ? '*' : '') }).join('|') + '#' + me + '#' + scope.jobDistance() +
          '#' + (scope.jobKind ? scope.jobKind(scope.data) : '') + '#' + kept.zoom + '#' + zoomKey()
      }
      // The +/- zoom lasts until another town, another distance, the same distance pressed again (scope.mapFit) or a new
      // set of jobs. Each time the map opens it starts fitted too: the HUD keeps its zoom across loading a save, which
      // left the map zoomed in on the jobs of the last game (MadMerick, 19 Dec: "when i first log in the map has not
      // reset to show all jobs").
      var zoomKey = function () {
        return (town() && town().id) + '|' + scope.jobDistance() + '|' + (scope.mapFit ? scope.mapFit() : 0) + '|' +
          pins().map(function (j) { return j.id }).join(',')
      }
      var tourMap = element[0].classList && element[0].classList.contains('ef-tourmap')
      scope.toggleLeg = function () { scope.focusLeg = !scope.focusLeg; draw() }
      if (!tourMap) { kept.zoom = 0; kept.zoomFor = null }
      scope.mapZoom = function (by) {
        kept.zoom = by === 0 ? 0 : Math.max(-4, Math.min(4, kept.zoom + by))
        kept.zoomFor = zoomKey()
        draw()
      }
      scope.mapZoomed = function () { return kept.zoom !== 0 }

      function image(src) {
        var im = kept.images[src]
        if (!im && typeof Image !== 'undefined') {
          im = kept.images[src] = new Image()
          im.onload = function () { if (!disposed) draw() }
          im.onerror = function () { im.failed = true }
          im.src = src
        }
        return im
      }
      // Asks Lua for the tiles the map covers (Earth's server fetches the missing ones), every second while some are
      // missing; nothing comes back when Earth can't, and the map stays dark.
      // The road route of the job picked: asked of Lua once a second while a job is picked (picking it sets the GPS,
      // which plans the route). Nothing comes back on an Earth without route points, and the straight line stays.
      var askingRoute = false, routeAskedAt = 0
      function askRoute() {
        if (askingRoute || typeof bngApi === 'undefined' || !bngApi.engineLua || Date.now() - routeAskedAt < 1000) return
        askingRoute = true; routeAskedAt = Date.now()
        bngApi.engineLua('earthFreight_core and earthFreight_core.mapRoute and earthFreight_core.mapRoute() or nil', function (r) {
          askingRoute = false
          if (disposed) return
          var next = r && typeof r === 'object' && Array.isArray(r.points) ? r : null
          var changed = (next && next.version) !== (kept.route && kept.route.version) || !next !== !kept.route
          kept.route = next
          if (changed) draw()
        })
      }

      function askTiles() {
        if (asking || !lastTiles.length || typeof bngApi === 'undefined' || !bngApi.engineLua) return
        var missing = lastTiles.filter(function (t) { return !kept.ready['sat/' + t.z + '/' + t.x + '/' + t.y] })
        if (!missing.length || Date.now() - askedAt < 900) return
        asking = true; askedAt = Date.now()
        var list = JSON.stringify(missing.slice(0, 64).map(function (t) { return [t.z, t.x, t.y] }))
        bngApi.engineLua("earthFreight_core and earthFreight_core.mapTiles and earthFreight_core.mapTiles(jsonDecode('" + list + "')) or nil", function (r) {
          asking = false
          if (disposed || !r || typeof r !== 'object' || typeof r.dir !== 'string') return
          kept.dir = r.dir
          var added = false
          ;(Array.isArray(r.ready) ? r.ready : []).forEach(function (k) {
            if (typeof k !== 'string') return
            var real = k.indexOf('sat/') === 0, key = real ? k : 'sat/' + k.slice(5)
            if (real || !kept.ready[key]) { if (kept.ready[key] !== (real ? 'sat' : 'satp')) added = true; kept.ready[key] = real ? 'sat' : 'satp' }
          })
          if (added) draw()
        })
      }

      function drawMe(me, h, anyTile, guide) {
        if (guide) {
          ctx.save()
          ctx.translate(guide.x, guide.y); ctx.rotate(guide.angle)
          ctx.beginPath()
          if (guide.edge) {
            ctx.moveTo(-7, -10); ctx.lineTo(6, 0); ctx.lineTo(-7, 10)
          } else {
            ctx.arc(0, 0, 14, 0, Math.PI * 2)
          }
          ctx.lineWidth = 7; ctx.strokeStyle = '#0a0f15'; ctx.stroke()
          ctx.lineWidth = 4; ctx.strokeStyle = '#44efda'; ctx.stroke()
          ctx.restore()
        }
        // You: a white arrow the way you face.
        ctx.save(); ctx.translate(me.x, me.y); ctx.rotate(((you() && you().heading) || 0) * Math.PI / 180)
        ctx.beginPath(); ctx.moveTo(0, -11); ctx.lineTo(8, 9); ctx.lineTo(0, 4); ctx.lineTo(-8, 9); ctx.closePath()
        ctx.fillStyle = '#fff'; ctx.fill(); ctx.lineWidth = 1.5; ctx.strokeStyle = '#000'; ctx.stroke()
        ctx.restore()
        ctx.font = 'bold 12px sans-serif'; ctx.fillStyle = '#86b4d2'; ctx.fillText('N \u2191', 8, 18)
        if (anyTile) { ctx.font = '10px sans-serif'; ctx.fillStyle = 'rgba(242,246,245,.75)'; ctx.fillText('Satellite: BeamNG.Earth', 8, h - 8) }
      }
      // The places before the jobs board opens: a dashed line to each, a pin, its name and how far.
      function drawPlaces(v, me, spots, w, h, anyTile) {
        ctx.font = 'bold 12px sans-serif'
        var items = spots.map(function (p) {
          var q = v.at(p.at)
          return { place: p, x: q.x, y: q.y, can: true, picked: p.picked, name: p.name, pay: p.sub, color: p.color,
            labelWidth: Math.max(ctx.measureText(p.name).width, ctx.measureText(p.sub).width) + 14 }
        })
        items.forEach(function (it) {
          ctx.beginPath(); ctx.moveTo(me.x, me.y); ctx.lineTo(it.x, it.y)
          if (it.picked) { ctx.setLineDash([]); ctx.lineWidth = 3.5; ctx.strokeStyle = '#f5c542' } else { ctx.setLineDash([3, 5]); ctx.lineWidth = 1.5; ctx.strokeStyle = 'rgba(201,214,210,.35)' }
          ctx.stroke()
        })
        ctx.setLineDash([])
        // The pickup point and the GPS's place get their labels first.
        items.sort(function (a, b) { return (b.picked ? 1 : 0) - (a.picked ? 1 : 0) || (b.place.big ? 1 : 0) - (a.place.big ? 1 : 0) })
        ctx.font = '12px sans-serif'
        var note = town() ? 'Jobs show here at the pickup point. Click a place for GPS.' : 'Click a place to set the GPS there.'
        var nw = ctx.measureText(note).width
        var noteBox = { x: w - nw - 18, y: h - 24, w: nw + 12, h: 18 }
        ctx.font = 'bold 12px sans-serif'
        placeLabels(items, w, h, [noteBox, { x: w - 250, y: 0, w: 250, h: 34 }, { x: 0, y: 0, w: 40, h: 26 }])
        items.slice().reverse().forEach(function (it) {
          if (it.picked) { ctx.beginPath(); ctx.arc(it.x, it.y, 15, 0, Math.PI * 2); ctx.lineWidth = 3; ctx.strokeStyle = '#f5c542'; ctx.stroke() }
          ctx.beginPath(); ctx.arc(it.x, it.y, it.place.big ? 9 : 6, 0, Math.PI * 2)
          ctx.fillStyle = it.color; ctx.fill(); ctx.lineWidth = 2.5; ctx.strokeStyle = '#0a0f15'; ctx.stroke()
          if (it.label) {
            var r = it.label
            ctx.fillStyle = it.picked ? '#f5c542' : 'rgba(10,15,21,.88)'; ctx.fillRect(r.x, r.y, r.w, r.h)
            if (!it.picked) { ctx.lineWidth = 1; ctx.strokeStyle = '#4d6f86'; ctx.strokeRect(r.x + 0.5, r.y + 0.5, r.w - 1, r.h - 1) }
            ctx.fillStyle = it.picked ? '#0a0f15' : it.place.big ? '#9ccbe8' : '#f2f6f5'; ctx.fillText(it.name, r.x + 7, r.y + 14)
            ctx.fillStyle = it.picked ? '#0a0f15' : '#c9d6d2'; ctx.fillText(it.pay, r.x + 7, r.y + 28)
          }
          hits.push({ place: it.place, x: it.x, y: it.y, r: it.label })
        })
        ctx.font = '12px sans-serif'
        ctx.fillStyle = 'rgba(10,15,21,.8)'; ctx.fillRect(noteBox.x, noteBox.y, noteBox.w, noteBox.h)
        ctx.fillStyle = '#c9d6d2'; ctx.fillText(note, noteBox.x + 6, h - 11)
      }

      function drawTiles(v) {
        var w = v.w, h = v.h
        // Satellite tiles where Earth has them, darkened so the pins stand out.
        lastTiles = tilesFor(v)
        var anyTile = false
        if (kept.dir) {
          var size = TILE * v.scale
          lastTiles.forEach(function (t) {
            var kind = kept.ready['sat/' + t.z + '/' + t.x + '/' + t.y]
            if (!kind) return
            var im = image(kept.dir + (kind === 'satp' ? 'prov/' : '') + t.z + '/' + t.x + '/' + t.y + '.jpg')
            if (im && im.complete && im.naturalWidth && !im.failed) {
              ctx.drawImage(im, w / 2 + (t.sx * TILE - v.c.x) * v.scale, h / 2 + (t.y * TILE - v.c.y) * v.scale, size + 0.5, size + 0.5)
              anyTile = true
            }
          })
          if (anyTile) { ctx.fillStyle = 'rgba(10,15,21,.35)'; ctx.fillRect(0, 0, w, h) }
        }
        askTiles()
        return anyTile
      }
      function drawTour(t, w, h) {
        if (!t || !Array.isArray(t.stops) || t.stops.length < 2 || !t.stops.every(valid)) return
        var v = tourView(t, w, h, scope.focusLeg)
        // Natural Earth 1:50m countries (public domain), Web Mercator.
        var base = image('/ui/modules/apps/TruckingCareerDC/tourWorld.png')
        if (base && base.complete && base.naturalWidth) {
          var left = w / 2 - v.c.x * v.scale
          left -= Math.ceil(left / v.span) * v.span
          for (; left < w; left += v.span) ctx.drawImage(base, left, h / 2 - v.c.y * v.scale, v.span, v.span)
        }
        var satellite = drawTiles(v)
        var colors = { done: '#56e5ac', active: '#ffce44', ahead: '#d2e0ed' }
        function line(a, b, color, sea, shift) {
          ctx.beginPath(); ctx.moveTo(a.x + shift, a.y); ctx.lineTo(b.x + shift, b.y)
          ctx.setLineDash(sea ? [6, 5] : [])
          ctx.strokeStyle = '#08151e'; ctx.lineWidth = 5; ctx.stroke()
          ctx.strokeStyle = color; ctx.lineWidth = 2.5; ctx.stroke()
          ctx.setLineDash([])
        }
        function dot(q, r, fill, border) {
          ctx.beginPath(); ctx.arc(q.x, q.y, r, 0, Math.PI * 2)
          ctx.fillStyle = fill; ctx.fill(); ctx.lineWidth = 2; ctx.strokeStyle = border; ctx.stroke()
        }
        var legs = tourLegs(t, v)
        ;['ahead', 'done', 'active'].forEach(function (status) {
          legs.forEach(function (l) {
            if (l.status !== status) return
            var a = l.a, b = l.b
            ;[-v.span, 0, v.span].forEach(function (shift) {
              line(a, b, colors[status], l.sea, shift)
              if (status === 'active' && !l.sea && t.leg > 0) {
                var f = t.leg / 100, p = { x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f }
                line(a, p, colors.done, false, shift)
                dot({ x: p.x + shift, y: p.y }, 5, '#fff', '#08151e')
              }
            })
          })
        })
        t.stops.forEach(function (s, i) {
          dot(v.at(s), 3.5, i < t.done ? colors.done : colors.ahead, '#08151e')
        })
        var next = t.stops[Math.min(t.done, t.stops.length - 1)], q = v.at(next)
        var color = t.complete ? colors.done : colors.active
        dot(q, 7, '#08151e', color)
        ctx.font = 'bold 13px sans-serif'
        if (scope.focusLeg && t.done && !t.complete) {
          var start = t.stops[t.done - 1], from = v.at(start)
          var sw = ctx.measureText(start.name).width + 16
          var sx = Math.max(3, Math.min(w - sw - 3, from.x - sw / 2))
          var sy = from.y + 36 > h ? from.y - 34 : from.y + 10
          ctx.fillStyle = '#08151e'; ctx.fillRect(sx, sy, sw, 24)
          ctx.fillStyle = colors.done; ctx.fillText(start.name, sx + 8, sy + 16)
        }
        var label = next.name, width = ctx.measureText(label).width + 16
        var x = Math.max(3, Math.min(w - width - 3, q.x - width / 2)), y = q.y < 40 ? q.y + 12 : q.y - 36
        ctx.fillStyle = '#08151e'; ctx.fillRect(x, y, width, 24)
        ctx.fillStyle = color; ctx.fillText(label, x + 8, y + 16)
        ctx.font = '11px sans-serif'; ctx.fillStyle = '#e0edf4'
        ctx.fillText(satellite ? 'Satellite: BeamNG.Earth' : 'Natural Earth', 8, h - 7)
      }
      function draw() {
        if (disposed || !ctx || !canvas) return
        var w = canvas.clientWidth, h = canvas.clientHeight, ratio = window.devicePixelRatio || 1
        if (!w || !h) return
        if (canvas.width !== Math.round(w * ratio) || canvas.height !== Math.round(h * ratio)) {
          canvas.width = Math.round(w * ratio); canvas.height = Math.round(h * ratio)
        }
        ctx.setTransform(ratio, 0, 0, ratio, 0, 0)
        ctx.fillStyle = '#0f1a1f'
        ctx.fillRect(0, 0, w, h)
        hits = []
        if (tourMap) return drawTour(scope.data && scope.data.tour, w, h)
        var c = centre()
        if (!c) return
        if (kept.zoomFor !== zoomKey()) { kept.zoom = 0; kept.zoomFor = zoomKey() }
        var list = pins(), spots = list.length ? [] : places()
        var picked = list.filter(function (j) { return scope.jobOpen(j.id) })[0]
        if (picked) askRoute()
        var road = picked && routeFits(kept.route, picked, c) ? kept.route.points : null
        // The road route is fitted on the map too, every 20th point of it.
        var fit = list.length ? list : spots
        if (road) {
          fit = fit.slice()
          for (var ri = 0; ri < road.length; ri += 20) fit.push({ at: { latitude: road[ri][0], longitude: road[ri][1] } })
        }
        var v = view(c, fit, w, h, kept.zoom)
        var anyTile = drawTiles(v)
        var me = v.at(c)
        // Two rings round you, with their distance.
        var ring = ringMetres(v)
        ctx.setLineDash([5, 6]); ctx.lineWidth = 1.5; ctx.strokeStyle = anyTile ? 'rgba(242,246,245,.45)' : '#2c4252'
        ctx.font = '12px sans-serif'; ctx.fillStyle = anyTile ? '#dfe7e4' : '#5f7d90'
        ;[ring / 2, ring].forEach(function (m) {
          var r = m / v.metresPerPixel
          ctx.beginPath(); ctx.arc(me.x, me.y, r, 0, Math.PI * 2); ctx.stroke()
          if (r > 26) ctx.fillText(scope.dist ? scope.dist(m) : Math.round(m / 1000) + ' km', me.x + 4, me.y - r - 4)
        })
        ctx.setLineDash([])
        var guide = town() && tourGuide(v, scope.data.tour)
        if (guide) {
          ctx.save()
          ctx.beginPath(); ctx.moveTo(me.x, me.y); ctx.lineTo(guide.x, guide.y)
          ctx.setLineDash([10, 6]); ctx.lineWidth = 3; ctx.strokeStyle = '#44efda'; ctx.stroke()
          ctx.restore()
        }
        var open = list.filter(function (j) { return scope.jobOpen(j.id) })[0]
        if (spots.length) {
          drawPlaces(v, me, spots, w, h, anyTile)
          drawMe(me, h, anyTile, guide)
          return
        }
        // Faint lines out to each job, and a gold one to the job picked: along the road when the GPS has planned it.
        groupPins(list).forEach(function (g) {
          var j = g.jobs.indexOf(open) >= 0 ? open : g.jobs[0]
          var q = v.at(g.at)
          if (j === open && road) {
            ctx.beginPath()
            road.forEach(function (p, i) { var r = v.at({ latitude: p[0], longitude: p[1] }); if (i) ctx.lineTo(r.x, r.y); else ctx.moveTo(r.x, r.y) })
            ctx.setLineDash([]); ctx.lineJoin = 'round'; ctx.lineWidth = 6; ctx.strokeStyle = 'rgba(10,15,21,.7)'; ctx.stroke()
            ctx.lineWidth = 3.5; ctx.strokeStyle = '#f5c542'; ctx.stroke()
            return
          }
          ctx.beginPath(); ctx.moveTo(me.x, me.y); ctx.lineTo(q.x, q.y)
          if (j === open) { ctx.setLineDash([]); ctx.lineWidth = 3.5; ctx.strokeStyle = '#f5c542' } else { ctx.setLineDash([3, 5]); ctx.lineWidth = 1.5; ctx.strokeStyle = 'rgba(201,214,210,.45)' }
          ctx.stroke()
        })
        ctx.setLineDash([])
        // Pins, those the car can't take grey; then their labels where they fit (the picked one first).
        ctx.font = 'bold 12px sans-serif'
        var money = function (n) { return '$' + Math.round(n).toLocaleString('en-US') }
        var items = groupPins(list).map(function (g) {
          var q = v.at(g.at), best = g.jobs[0], can = best.units > 0
          var takeable = g.jobs.filter(function (j) { return j.units > 0 })
          var name = best.drop ? 'Off-road drop' : best.to
          var pay = !can ? (best.fluid ? 'needs a tank' : 'needs a cargo box')
            : takeable.length > 1 ? takeable.length + ' jobs, up to ' + money(best.pay) : money(best.pay)
          var picked = g.jobs.indexOf(open) >= 0
          if (picked && takeable.length > 1) pay = money(open.pay) + ' (' + (takeable.indexOf(open) + 1) + ' of ' + takeable.length + ')'
          return { group: g, job: best, x: q.x, y: q.y, can: can, name: name, pay: pay, picked: picked,
            color: best.contract ? '#eb5757' : can ? (scope.dotColor(best.level) === '#7d8b88' ? '#e6ecea' : scope.dotColor(best.level)) : '#56636b',
            labelWidth: Math.max(ctx.measureText(name).width, ctx.measureText(pay).width) + 14 }
        })
        items.sort(function (a, b) { return (b.picked ? 1 : 0) - (a.picked ? 1 : 0) || (b.can ? 1 : 0) - (a.can ? 1 : 0) || (b.job.pay || 0) - (a.job.pay || 0) })
        var reserved = [{ x: w - 250, y: 0, w: 250, h: 34 }, { x: 0, y: 0, w: 40, h: 26 }]
        if (guide) reserved.push({ x: guide.x - 18, y: guide.y - 18, w: 36, h: 36 })
        placeLabels(items, w, h, reserved)
        items.slice().reverse().forEach(function (it) {
          if (it.picked) { ctx.beginPath(); ctx.arc(it.x, it.y, 15, 0, Math.PI * 2); ctx.lineWidth = 3; ctx.strokeStyle = '#f5c542'; ctx.stroke() }
          ctx.beginPath(); ctx.arc(it.x, it.y, it.picked ? 9 : 7, 0, Math.PI * 2)
          ctx.fillStyle = it.color; ctx.fill(); ctx.lineWidth = 2.5; ctx.strokeStyle = '#0a0f15'; ctx.stroke()
          if (it.label) {
            var r = it.label
            ctx.fillStyle = it.picked ? '#f5c542' : 'rgba(10,15,21,.88)'; ctx.fillRect(r.x, r.y, r.w, r.h)
            if (!it.picked) { ctx.lineWidth = 1; ctx.strokeStyle = it.can ? '#4d6f86' : '#2c3a42'; ctx.strokeRect(r.x + 0.5, r.y + 0.5, r.w - 1, r.h - 1) }
            ctx.fillStyle = it.picked ? '#0a0f15' : it.can ? '#f2f6f5' : '#7d8b88'; ctx.fillText(it.name, r.x + 7, r.y + 14)
            ctx.fillStyle = it.picked ? '#0a0f15' : it.can ? it.color : '#7d8b88'; ctx.fillText(it.pay, r.x + 7, r.y + 28)
          }
          if (it.can) hits.push({ group: it.group, x: it.x, y: it.y, r: it.label })
        })
        drawMe(me, h, anyTile, guide)
      }

      // A pin (or its label) picks its job: its row opens below, with Take job, and comes into view.
      if (!tourMap && canvas && canvas.addEventListener) {
        canvas.addEventListener('click', function (ev) {
          var box = canvas.getBoundingClientRect(), x = ev.clientX - box.left, y = ev.clientY - box.top
          var hit = null, best = 16
          hits.forEach(function (p) {
            var d = Math.hypot(p.x - x, p.y - y)
            if (d < best) { best = d; hit = p }
          })
          if (!hit) hits.forEach(function (p) { if (!hit && p.r && x >= p.r.x && x <= p.r.x + p.r.w && y >= p.r.y && y <= p.r.y + p.r.h) hit = p })
          if (hit && hit.place) { scope.$evalAsync(function () { hit.place.go() }); return }
          var job = hit && nextJob(hit.group, scope.jobOpen)
          if (!job) return
          scope.$evalAsync(function () {
            var opening = !scope.jobOpen(job.id)
            if (opening) scope.toggleJob(job.id)
            // The GPS result has its own sound. Only click for a plain selection.
            if (scope.data && scope.data.gpsAllowed && !job.gps && scope.gpsJob && !job.drop && !(job.contract && job.contract.special)) scope.gpsJob(job)
            else if (opening && scope.cabPin) scope.cabPin()
            setTimeout(function () {
              var rows = document.querySelectorAll ? document.querySelectorAll('[data-job]') : []
              for (var i = 0; i < rows.length; i++) {
                if (rows[i].getAttribute('data-job') === String(job.id) && rows[i].offsetParent !== null) {
                  if (rows[i].scrollIntoView) rows[i].scrollIntoView({ block: 'nearest', behavior: 'smooth' })
                  break
                }
              }
            }, 50)
          })
        })
      }
      if (tourMap) scope.$watch(function () {
        var t = scope.data && scope.data.tour
        return t && [t.done, t.leg, t.paused].join('/')
      }, draw)
      else scope.$watch(function () { return signature() + '#' + (scope.data && scope.data.town && pins().filter(function (j) { return scope.jobOpen(j.id) }).map(function (j) { return j.id }).join()) }, function () { draw() })
      // Tiles keep coming after the board stops changing, and the map's size can change with the window.
      var tick = setInterval(function () { if (!disposed) draw() }, 1000)
      scope.$on('$destroy', function () { disposed = true; clearInterval(tick) })
      draw()
      // The map has no size until the page lays it out, so draw again straight after, not a second later.
      setTimeout(function () { if (!disposed) draw() }, 30)
    }
  }
}
