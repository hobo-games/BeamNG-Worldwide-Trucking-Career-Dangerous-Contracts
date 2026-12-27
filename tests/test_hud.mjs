import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import vm from 'node:vm'
import test from 'node:test'

import { app, fixed, help, html, source } from './hud_fixture.mjs'

// The cards that hang under the dash, in the app's corner.
const corner = html.slice(html.indexOf('class="ef-corner"'), html.indexOf('class="ef-start"'))
// The desk: the big window in the middle of the screen, with every page.
const desk = html.slice(html.indexOf('class="ef-desk"'))
// The jobs board, at the top of the desk's Town page, and the rest of that page, which only lists jobs.
const jobsBoard = html.slice(html.indexOf('class="ef-jobsboard"'), html.indexOf('<div ng-if="data.town">', html.indexOf('class="ef-jobsboard"')))
// The Jobs page: your job on top (a route pane), the town's board and list (the town pane), then nearby (a route pane).
const townStart = html.indexOf(`ng-if="jobsPane('town')"`), routeRest = html.indexOf(`ng-if="jobsPane('route')"`, townStart)
const townPane = html.slice(townStart, routeRest)
const routePanes = html.slice(html.indexOf(`ng-if="jobsPane('route')"`), townStart) + html.slice(routeRest, html.indexOf(`ng-if="tab === 'garage'"`))
const townList = townPane.replace(jobsBoard, '')

// Synchronise the initial closed freight panel before counting button commands.
function readyApp() {
  const a = app()
  a.state({ state: 'READY' })
  assert.deepEqual(a.commands, [fixed("uiMounted(true)"), fixed("setFreightPanel('')")])
  return a
}

test('app mounts and resynchronizes', () => {
  const a = app()
  assert.match(a.commands[0], /uiMounted\(true\)/)
  a.advance(3000)
  assert.match(a.commands[1], /uiMounted\(true\)/)
  assert.equal(a.scope.data.saveAllowed, false)
})
test('Dispatch offers Stickman GPS and launches or copies its browser hub address', () => {
  const a = app()
  const page = a.scope.pages.find(page => page.id === 'stickman_gps')
  assert.equal(page.label, 'Stickman GPS')
  assert.match(html, /tab === 'stickman_gps'[\s\S]*?ng-click="openNavigation\(\)"/)
  const url = 'http://127.0.0.1:47170/window/stickman_gps'
  a.state({ state: 'READY', navigation: { url } })
  a.scope.openNavigation()
  assert.equal(a.commands.at(-1), fixed('openNavigation()'))
  a.scope.copyNavigation()
  assert.equal(a.commands.at(-1), 'setClipboard("' + url + '")')
})
test('buttons only send fixed commands when Lua enabled them', () => {
  const a = readyApp()
  const buttons = {
    save: ['saveAllowed', 'save()'],
    requestRepairQuote: ['repairQuoteAllowed', 'requestRepairQuote()'], repairVehicle: ['repairAllowed', 'repairVehicle()'],
    buyParts: ['buyPartsAllowed', 'buyParts()'], revertParts: ['revertPartsAllowed', 'revertParts()'],
    buyCar: ['buyCarAllowed', 'buyCar(false)'], keepCar: ['keepCarAllowed', 'buyCar(true)'], revertCar: ['revertCarAllowed', 'revertCar()'],
    newGame: ['newGameAllowed', 'newGame()'], abandonJob: ['abandonAllowed', 'abandonJob()'],
    teleportToResume: ['teleportAllowed', 'teleportToResume()'], startHere: ['startHereAllowed', 'startHere()']
  }
  for (const [name, [flag, body]] of Object.entries(buttons)) {
    const count = a.commands.length
    a.state({ state: 'READY' }); a.scope[name]()
    assert.equal(a.commands.length, count, name + ' refused when not allowed')
    a.state({ state: 'READY', [flag]: true }); a.scope[name]()
    assert.equal(a.commands.at(-1), fixed(body), name)
  }
})
test('Buy second hand opens the list, and a car is only bought by its slot when Lua allows it', () => {
  const a = app()
  a.scope.openUsedCars(true); assert.equal(a.commands.at(-1), fixed('openUsedCars(true)'))
  a.scope.openUsedCars(false); assert.equal(a.commands.at(-1), fixed('openUsedCars(false)'))
  const count = a.commands.length
  a.scope.buyUsedCar({ slot: 1, allowed: false }); a.scope.buyUsedCar({ slot: '1); x(', allowed: true })
  a.scope.buyUsedCar({ slot: 1.5, allowed: true }); a.scope.buyUsedCar(null)
  assert.equal(a.commands.length, count, 'refused unless allowed, with a whole slot')
  a.scope.buyUsedCar({ slot: 2, allowed: true }); assert.equal(a.commands.at(-1), fixed('buyUsedCar(2)'))
})

test('Trailer buttons only call Lua when it allows them, and a trailer is bought from the vehicle menu', () => {
  const a = readyApp()
  assert.equal(a.scope.openTrailers, undefined, 'no Buy new trailer list'); assert.equal(a.scope.buyTrailer, undefined)
  assert.ok(!html.includes('Buy new trailer'), 'no Buy new trailer button')
  // The trailer bill: Buy only when Lua allows it, Undo whenever there is a bill.
  let count = a.commands.length
  a.state({ state: 'READY', trailer: {} }); a.scope.buyPickedTrailer(); a.scope.undoPickedTrailer()
  a.state({ state: 'READY', trailer: { bill: { price: 5000, payAllowed: false } } }); a.scope.buyPickedTrailer()
  assert.equal(a.commands.length, count, 'refused unless allowed')
  a.state({ state: 'READY', trailer: { bill: { price: 5000, payAllowed: true } } }); a.scope.buyPickedTrailer()
  assert.equal(a.commands.at(-1), fixed('buyPickedTrailer()'))
  a.scope.undoPickedTrailer(); assert.equal(a.commands.at(-1), fixed('undoPickedTrailer()'))
  const buttons = {
    cancelStoreTrailer: ['storeArmed', 'cancelStoreTrailer()'],
    bringOutTrailer: ['bringOutAllowed', 'bringOutTrailer()'], sellTrailer: ['sellAllowed', 'sellTrailer()'],
    repairTrailer: ['repairAllowed', 'repairTrailer()']
  }
  for (const [name, [flag, body]] of Object.entries(buttons)) {
    count = a.commands.length
    a.state({ state: 'READY', trailer: {} }); a.scope[name]()
    assert.equal(a.commands.length, count, name + ' refused when not allowed')
    a.state({ state: 'READY', trailer: { [flag]: true } }); a.scope[name]()
    assert.equal(a.commands.at(-1), fixed(body), name)
  }
  // Storing goes to a place: the base (Park at base or Send to base) or the depot, each when allowed.
  count = a.commands.length
  a.state({ state: 'READY', trailer: {} }); a.scope.storeTrailer('base'); a.scope.storeTrailer('depot')
  a.state({ state: 'READY', trailer: { parkAllowed: true, depotAllowed: true } }); a.scope.storeTrailer('garage')
  assert.equal(a.commands.length, count, 'refused unless allowed, and only to the base or the depot')
  a.scope.storeTrailer('base'); assert.equal(a.commands.at(-1), fixed("storeTrailer('base')"))
  a.state({ state: 'READY', trailer: { sendAllowed: true } }); a.scope.storeTrailer('base'); assert.equal(a.commands.at(-1), fixed("storeTrailer('base')"), 'Send to base')
  a.state({ state: 'READY', trailer: { depotAllowed: true } }); a.scope.storeTrailer('depot'); assert.equal(a.commands.at(-1), fixed("storeTrailer('depot')"))
  a.state({ state: 'READY', trailer: { storeArmed: 'depot' } }); a.scope.storeTrailer('depot'); assert.equal(a.commands.at(-1), fixed("storeTrailer('depot')"), 'confirm after the warning')
  // Your trailers: Hitch, Swap and Sell on each parked trailer, by its place on the list.
  count = a.commands.length
  a.scope.hitchSpareTrailer({ index: 1, hitchAllowed: false }); a.scope.swapTrailers({ index: 1 })
  a.scope.hitchSpareTrailer({ index: '1); x(', hitchAllowed: true }); a.scope.sellSpareTrailer({ index: 0 }); a.scope.sellSpareTrailer(null)
  assert.equal(a.commands.length, count, 'refused unless allowed, with a whole place on the list')
  a.scope.hitchSpareTrailer({ index: 2, hitchAllowed: true }); assert.equal(a.commands.at(-1), fixed('hitchSpareTrailer(2)'))
  a.scope.swapTrailers({ index: 1, swapAllowed: true }); assert.equal(a.commands.at(-1), fixed('swapTrailers(1)'))
  a.scope.swapTrailers({ index: 3, swapArmed: true }); assert.equal(a.commands.at(-1), fixed('swapTrailers(3)'), 'confirm a swap')
  a.scope.sellSpareTrailer({ index: 2 }); assert.equal(a.commands.at(-1), fixed('sellSpareTrailer(2)'))
})

test('road trains: Add to rig, Park and the 5th trailer slot only call Lua when allowed', () => {
  const a = app()
  a.state({ state: 'READY', trailer: { slots: { buyAllowed: false } } })
  const count = a.commands.length
  a.scope.addToRig({ index: 1 }); a.scope.addToRig({ index: '1); x(', rigAllowed: true }); a.scope.addToRig(null)
  a.scope.parkFromRig({ index: 1 }); a.scope.parkFromRig({ index: 10, parkAllowed: true })
  a.scope.buyTrailerSlot()
  assert.equal(a.commands.length, count, 'refused unless allowed, with a whole place on the list')
  a.scope.addToRig({ index: 2, rigAllowed: true }); assert.equal(a.commands.at(-1), fixed('addToRig(2)'))
  a.scope.parkFromRig({ index: 1, parkAllowed: true }); assert.equal(a.commands.at(-1), fixed('parkFromRig(1)'))
  a.state({ state: 'READY', trailer: { slots: { buyAllowed: true } } })
  a.scope.buyTrailerSlot(); assert.equal(a.commands.at(-1), fixed('buyTrailerSlot()'))
})

test('trailer parts bill: Pay only calls Lua when it allows it, and Undo needs a bill', () => {
  const a = readyApp()
  const count = a.commands.length
  a.state({ state: 'READY' }); a.scope.buyTrailerParts(); a.scope.revertTrailerParts()
  a.state({ state: 'READY', trailerPartsChange: { cost: 1500, payAllowed: false } }); a.scope.buyTrailerParts()
  assert.equal(a.commands.length, count, 'refused unless allowed')
  a.state({ state: 'READY', trailerPartsChange: { cost: 1500, payAllowed: true } }); a.scope.buyTrailerParts()
  assert.equal(a.commands.at(-1), fixed('buyTrailerParts()'))
  a.scope.revertTrailerParts()
  assert.equal(a.commands.at(-1), fixed('revertTrailerParts()'))
  assert.ok(html.includes('Trailer parts bill'), 'the bill is on the Garage tab')
  assert.ok(!html.includes('Buy trailer parts'), 'changed in the game\'s parts menu, not with a button')
})
test('paying a bill asks to confirm that total, and a new total asks again', () => {
  const a = app()
  a.state({ state: 'READY', partsChange: { cost: 500 }, buyPartsAllowed: true })
  assert.equal(a.scope.isConfirming('parts', 500), false)
  a.scope.askToPay('parts', 500)
  assert.equal(a.scope.isConfirming('parts', 500), true, 'asks to confirm')
  assert.equal(a.scope.isConfirming('parts', 650), false, 'a changed bill asks again')
  assert.equal(a.scope.isConfirming('car', 500), false)
  a.scope.cancelPay(); assert.equal(a.scope.isConfirming('parts', 500), false, 'cancelled')
  assert.ok(html.includes('ng-click="cancelPay(); buyParts()"') && html.includes('ng-click="cancelPay(); buyCar()"'), 'only the confirm pays')
  assert.ok(html.includes('ng-click="cancelPay(); keepCar()"') && html.includes('ng-click="cancelPay(); claimHome()"'), 'keeping a car and buying a home confirm too')
})
test('Base: Buy this spot only calls Lua when it allows it, and Base is a tab', () => {
  const a = readyApp()
  assert.ok(a.scope.tabs.some(t => t.id === 'home' && t.label === 'Base'))
  let count = a.commands.length
  a.state({ state: 'READY' }); a.scope.claimHome()
  a.state({ state: 'READY', home: { claimAllowed: false } }); a.scope.claimHome()
  assert.equal(a.commands.length, count, 'refused unless allowed')
  a.state({ state: 'READY', home: { claimAllowed: true } }); a.scope.claimHome()
  assert.equal(a.commands.at(-1), fixed('claimHome()'))
  assert.ok(html.includes("ng-if=\"tab === 'home'\""), 'the Home tab has a panel')
  assert.ok(html.includes('ng-click="pickBase()"') && html.includes('ng-click="bookShipping(b.id)"'), 'Relocate lists the bases')
})
test('Relocate: Your base books a lone base at once, opens the list for several, and sends plain ids only', () => {
  const a = readyApp()
  const home = { id: 'home', name: 'Base', region: 'Penrith', fee: 150, allowed: true }
  a.state({ state: 'READY', arrived: true, shipping: { bases: [home] } })
  let count = a.commands.length
  a.scope.pickBase()
  assert.equal(a.commands.at(-1), fixed("bookShipping('home')"), 'one base: booked at once')
  a.state({ state: 'READY', arrived: true, shipping: { bases: [home, { id: 'outpost_1', name: 'Bormio', fee: 900, allowed: true }] } })
  count = a.commands.length
  a.scope.pickBase()
  assert.equal(a.commands.length, count, 'several: nothing booked yet'); assert.equal(a.scope.rToolOpen('bases'), true, 'the list opens')
  a.scope.bookShipping('outpost_1')
  assert.equal(a.commands.at(-1), fixed("bookShipping('outpost_1')"), 'a further base by its id')
  count = a.commands.length
  a.scope.bookShipping("x'); os.exit() --")
  assert.equal(a.commands.length, count, 'nothing else is sent')
  assert.equal(a.scope.shortMoney(300), '$300'); assert.equal(a.scope.shortMoney(1400), '$1.4k'); assert.equal(a.scope.shortMoney(30000), '$30k')
  assert.equal(a.scope.shortMoney(4000), '$4k')
})
test('Your cars: Drive and Sell only send a plain slot number, when Lua allows them', () => {
  const a = readyApp()
  const count = a.commands.length
  a.scope.swapCars({ index: 1, driveAllowed: false }); a.scope.sellParkedCar({ index: 1, sellAllowed: false })
  a.scope.swapCars({ index: '1); evil(', driveAllowed: true }); a.scope.sellParkedCar({ index: 0, sellAllowed: true })
  a.scope.swapCars(null)
  assert.equal(a.commands.length, count, 'refused')
  a.scope.swapCars({ index: 2, driveAllowed: true })
  assert.equal(a.commands.at(-1), fixed('swapCars(2)'))
  a.scope.sellParkedCar({ index: 3, sellAllowed: true })
  assert.equal(a.commands.at(-1), fixed('sellParkedCar(3)'))
  assert.equal(JSON.stringify(a.scope.fleetEmpty({ used: 2, slots: 5 })), '[3,4,5]', 'the empty slots are numbered')
  assert.ok(html.includes('ng-click="cancelPay(); sellParkedCar(car)"'), 'Sell confirms first')
  const before = a.commands.length
  a.state({ state: 'READY', fleet: { buySlot: { price: 200000 } } }); a.scope.buyCarSlot()
  assert.equal(a.commands.length, before, 'Buy a 4th slot refused unless allowed')
  a.state({ state: 'READY', fleet: { buySlot: { price: 200000, allowed: true } } }); a.scope.buyCarSlot()
  assert.equal(a.commands.at(-1), fixed('buyCarSlot()'))
  assert.ok(html.includes('ng-click="cancelPay(); buyCarSlot()"'), 'buying a slot confirms first')
})
test('town buttons only send fixed commands, with plain ids, when Lua enabled them', () => {
  const a = readyApp()
  const job = { id: 'food_gn1', allowed: false }
  a.state({ state: 'READY', town: { jobs: [job], delivery: { allowed: false } } })
  a.scope.takeJob(job); a.scope.deliverJob(); a.scope.refuel()
  assert.equal(a.commands.length, 2)
  a.state({ state: 'READY', town: { refuelAllowed: true, delivery: { allowed: true } } })
  a.scope.takeJob({ id: "food_gn1') os.exit() --", allowed: true }); a.scope.takeJob(null)
  assert.equal(a.commands.length, 2, 'odd ids never sent')
  a.state({ state: 'READY', town: {}, load: { to: 'X' } })
  a.scope.takeJob({ id: 'food_gn1', allowed: true })
  assert.equal(a.commands.length, 2, 'not with a job on board')
  a.state({ state: 'READY', town: { delivery: { allowed: true } }, refuel: { allowed: true } })
  a.scope.takeJob({ id: 'food_gn2153471', allowed: true })
  assert.equal(a.commands.at(-1), fixed("takeJob('food_gn2153471', 100)"), 'a full load unless the slider moved')
  a.scope.shares.food_gn2153471 = '50'
  a.scope.takeJob({ id: 'food_gn2153471', allowed: true })
  assert.equal(a.commands.at(-1), fixed("takeJob('food_gn2153471', 50)"), 'the slider share')
  for (const odd of ['55', '0', '120', 'x); os.exit(', -10]) {
    a.scope.shares.food_gn2153471 = odd
    a.scope.takeJob({ id: 'food_gn2153471', allowed: true })
    assert.equal(a.commands.at(-1), fixed("takeJob('food_gn2153471', 100)"), 'odd shares take it all: ' + odd)
  }
  a.scope.deliverJob(); assert.equal(a.commands.at(-1), fixed('deliverJob()'))
  a.scope.refuel(); assert.equal(a.commands.at(-1), fixed('refuel()'))
})
test('the load slider shows a straight share of weight and pay as Lua works it out', () => {
  const a = app()
  const job = { id: 'bricks_gn1', units: 6, unitKg: 150, pay: 2400, allowed: true }
  a.state({ state: 'READY', town: { jobs: [job] } })
  assert.deepEqual({ ...a.scope.taken(job) }, { units: 6, kg: 900, pay: 2400 }, 'a full load to start')
  a.scope.shares.bricks_gn1 = '50'
  assert.equal(a.scope.shareOf(job), 50)
  assert.deepEqual({ ...a.scope.taken(job) }, { units: 3, kg: 450, pay: 1200 }, 'Bricks, 50%: 450 kg, $1,200')
  a.scope.shares.bricks_gn1 = '10'
  assert.deepEqual({ ...a.scope.taken(job) }, { units: 1, kg: 150, pay: 400 }, 'at least one unit')
  const three = { id: 'food_gn1', units: 3, unitKg: 50, pay: 1000 }
  a.scope.shares.food_gn1 = 50
  assert.deepEqual({ ...a.scope.taken(three) }, { units: 2, kg: 100, pay: 670 }, 'whole units, tens of dollars')
  assert.ok(html.includes('type="range" min="10" max="100" step="10" ng-model="shares[j.id]"'), 'a slider on each job')
})
test('the off-road drop delivers from the Route tab only when Lua allows it, with its arrow turned', () => {
  const a = readyApp()
  const drop = { distanceMetres: 1500, arrow: 90, inZone: false, radiusMetres: 100, delivery: { allowed: false, problem: 'Drive to the drop spot' } }
  a.state({ state: 'READY', load: { to: 'off-road drop', pay: 1700, drop } })
  a.scope.deliverJob(); assert.equal(a.commands.length, 2, 'not out of the zone')
  assert.equal(a.scope.tabAlert('route'), false)
  drop.inZone = true; drop.delivery = { allowed: true }
  a.scope.deliverJob(); assert.equal(a.commands.at(-1), fixed('deliverJob()'), 'delivered in the zone')
  assert.equal(a.scope.tabAlert('route'), true, 'the Route tab asks for attention')
  assert.equal(a.scope.arrowStyle(drop).transform, 'rotate(90deg)', 'the arrow turns right for a spot to the right')
  assert.equal(a.scope.arrowStyle({}).transform, 'rotate(0deg)', 'and points ahead without a heading')
  assert.ok(html.includes('ng-if="data.load.drop && (!data.load.contract || data.load.contract.started)"') && html.includes('ng-style="arrowStyle(data.load.drop)"'), 'the Route tab shows the arrow')
  assert.ok(html.includes('off-road drop'), 'the board names the drop')
})
test('a fluid job shows litres, or that it needs a tank', () => {
  const a = app()
  const water = { id: 'water_gn1', fluid: true, units: 40, unitLitres: 10, unitKg: 10, pay: 1320, allowed: true }
  a.state({ state: 'READY', town: { jobs: [water] } })
  a.scope.shares.water_gn1 = '50'
  assert.deepEqual({ ...a.scope.taken(water) }, { units: 20, kg: 200, pay: 660 }, 'half a tank: 200 L, 200 kg')
  assert.ok(html.includes('taken(j).units * j.unitLitres'), 'the board shows litres')
  assert.ok(html.includes('Needs a tank'), 'and says when a tank is needed')
  assert.ok(html.includes('{{volume(data.load.litres)}} of {{data.load.good | lowercase}}'), 'the job banner shows litres')
})
test('insurance is only claimed when Lua offers it', () => {
  const a = readyApp()
  a.state({ state: 'READY', insurance: { allowed: false } }); a.scope.claimInsurance()
  assert.equal(a.commands.length, 2)
  a.state({ state: 'READY', insurance: { allowed: true } }); a.scope.claimInsurance()
  assert.equal(a.commands.at(-1), fixed('claimInsurance()'))
})
test('an insurance debt is only paid off when Lua allows it', () => {
  const a = readyApp()
  a.state({ state: 'READY', insuranceDebt: { owed: 5000, payAllowed: false } }); a.scope.payInsurance()
  assert.equal(a.commands.length, 2)
  a.state({ state: 'READY', insuranceDebt: { owed: 5000, payAllowed: true } }); a.scope.payInsurance()
  assert.equal(a.commands.at(-1), fixed('payInsurance()'))
  assert.ok(html.includes('ng-click="payInsurance()"'), 'a Pay off button')
})
test('towing is only asked for when Lua allows it, from the Repair card, with the steps shown', () => {
  const a = readyApp()
  a.state({ state: 'READY', tow: { allowed: false, fee: 500 } }); a.scope.towHere(); a.scope.payTow(); a.scope.getOut()
  assert.equal(a.commands.length, 2)
  a.state({ state: 'READY', tow: { allowed: true, payAllowed: true, getOutAllowed: true, fee: 500 } })
  a.scope.towHere(); assert.equal(a.commands.at(-1), fixed('towHere()'))
  a.scope.payTow(); assert.equal(a.commands.at(-1), fixed('payTow()'))
  a.scope.getOut(); assert.equal(a.commands.at(-1), fixed('getOut()'))
  const repair = html.slice(html.indexOf("gToolOpen('tow'"), html.indexOf("data.refuel && gToolOpen('fuel')"))
  for (const part of ['ng-click="towHere()"', 'ng-click="payTow()"', 'ng-click="getOut()"', 'get out of your car', 'within {{short(data.tow.range)}}']) {
    assert.ok(repair.includes(part), part)
  }
  assert.ok(!html.includes('towToRoad'), 'no Tow to road button')
  assert.ok(repair.includes('<span ng-if="!(data.tow.fee > 0)">, free</span>'), 'a free tow says so')
})
test('a tow fee owed, or being on foot, turns off Buy parts and Buy new truck or trailer', () => {
  const a = app()
  a.state({ state: 'READY', garageLocked: 'Pay the $500 tow fee on the Repair card first.' })
  const before = a.commands.length
  a.scope.openPartsMenu(); a.scope.openTrailerYard(); a.scope.openCarYard(true)
  assert.equal(a.commands.length, before, 'the game menus stay shut')
  assert.ok(html.includes('ng-click="openPartsMenu()" ng-disabled="data.garageLocked"'), 'Buy parts off')
  assert.ok(html.includes('ng-click="openTrailerYard()" ng-disabled="data.garageLocked"'), 'Trailer Yard off')
  assert.ok(html.includes('ng-click="openCarYard(true)" ng-disabled="data.garageLocked"'), 'Car yard off')
  assert.ok(html.includes('ng-click="openUsedCars(true)" ng-disabled="data.garageLocked"'), 'Buy second hand off')
})
test('colours: green above the usual pay, red below, gold for a shortage or jackpot', () => {
  const a = app()
  assert.equal(a.scope.dotColor('high'), '#6fcf97'); assert.equal(a.scope.dotColor('low'), '#eb5757')
  assert.equal(a.scope.dotColor('sweet'), '#f2c94c'); assert.equal(a.scope.dotColor('normal'), '#7d8b88')
})
test('a serious crash opens the Garage tab, and a shortage marks the Route tab without opening it', () => {
  const a = app()
  a.state({ state: 'READY', arrived: true }); a.scope.setTab('relocate')
  a.state({ state: 'READY', arrived: true, shortages: [{ town: 'Katoomba' }] })
  assert.equal(a.scope.tab, 'relocate'); assert.equal(a.scope.tabAlert('route'), true)
  a.state({ state: 'READY', arrived: true, insurance: { allowed: true } })
  assert.equal(a.scope.tab, 'garage'); assert.equal(a.scope.tabAlert('garage'), true)
  assert.equal(a.scope.tabAlert('town'), false)
  a.state({ state: 'READY', arrived: true, town: { jobs: [{ id: 'x', allowed: true }] } })
  assert.equal(a.scope.tabAlert('town'), true, 'a job to take marks the Town tab')
})
test('an empty job list sent by Lua as {} does not break the Town tab', () => {
  const a = app()
  a.state({ state: 'READY', arrived: true, town: { id: 'gn1', name: 'Depot', jobs: {} }, vip: { jobs: {} } })
  assert.equal(a.scope.tabAlert('town'), false)
  assert.equal(a.scope.hasOutside({}), false)
  assert.equal(a.scope.kindCount('freight'), 0)
  assert.equal(a.scope.kindCount('vip'), 0)
})
test('arriving in a town opens the Town tab once, and leaving goes back to Route', () => {
  const a = app()
  a.state({ state: 'READY', arrived: true })
  assert.equal(a.scope.tab, 'route')
  a.state({ state: 'READY', arrived: true, town: { jobs: [] } })
  assert.equal(a.scope.tab, 'town')
  a.scope.setTab('garage'); a.state({ state: 'READY', arrived: true, town: { jobs: [] } })
  assert.equal(a.scope.tab, 'garage', 'the player can switch away')
  a.scope.setTab('town'); a.state({ state: 'READY', arrived: true })
  assert.equal(a.scope.tab, 'route')
  a.state({ state: 'READY', arrived: true, partsChange: { cost: 1 } })
  assert.equal(a.scope.tab, 'garage', 'a bill opens the Garage')
  assert.equal(a.scope.tabAlert('garage'), true)
})
test('one message: what just happened, then what to do, reused for Angular', () => {
  const a = app()
  assert.equal(a.scope.notice({ state: 'READY', arrived: true }), null, 'nothing to say while driving')
  const lost = a.scope.notice({ state: 'READY', arrived: true, flash: { kind: 'cancelled', title: 'LOAD LOST', text: 'x' } })
  assert.equal(lost.title, 'LOAD LOST'); assert.equal(lost.alert, true)
  const go = a.scope.notice({ state: 'READY', stateLabel: 'GO TO PENRITH', sessionStatus: 'Copy these' })
  assert.equal(go.title, 'GO TO PENRITH'); assert.equal(go, lost, 'the same object every time')
})
test('stale backend removes Save authorization, and destruction releases the timer', () => {
  const a = app()
  a.state({ state: 'READY', saveAllowed: true })
  a.advance(6001)
  assert.equal(a.scope.data.saveAllowed, false)
  a.handlers.$destroy()
  assert.equal(a.timers.size, 0)
  assert.match(a.commands.at(-1), /uiMounted\(false\)/)
})
test('coordinates copy as one latitude, longitude pair through the game clipboard', () => {
  const a = app()
  a.scope.copyCoordinates({ latitude: -33.75, longitude: 150.7 })
  assert.equal(a.commands.at(-1), 'setClipboard("-33.75000000, 150.70000000")')
  const count = a.commands.length
  for (const invalid of [null, {}, { latitude: 91, longitude: 0 }, { latitude: '0); x()', longitude: 0 }]) a.scope.copyCoordinates(invalid)
  assert.equal(a.commands.length, count)
})
test('the Ko-fi link sits only at the bottom of the start page, opens the browser and copies the link', () => {
  const a = app()
  a.scope.openKofi()
  assert.equal(a.commands.at(-1), 'if openWebBrowser then openWebBrowser("https://ko-fi.com/madmerick") end setClipboard("https://ko-fi.com/madmerick")')
  assert.equal(a.scope.intro.kofiOpened, true)
  const start = html.indexOf('class="ef-start"'), rest = html.indexOf('class="ef-relocate"', start)
  const at = html.indexOf('ng-click="openKofi()"')
  assert.ok(at > start && at < rest && at > html.indexOf('ng-click="newGame()"'), 'below Start over, on the start page')
  assert.equal(html.split('openKofi()').length, 2, 'nowhere else in the HUD')
})
test('the HUD keeps money, Save, the message and the load outside the tabs', () => {
  const panels = html.indexOf('role="tabpanel"')
  for (const always of ['ng-click="save()"', 'data.balance', 'notice(data)', 'trip(data).to', 'data.fuel.litres', 'copyCoordinates(data.resume)']) {
    assert.ok(html.indexOf(always) > -1 && html.indexOf(always) < panels, always)
  }
  for (const id of ['route', 'town']) assert.ok(html.includes(`ng-if="jobsPane('${id}')"`), id)
  for (const id of ['garage', 'relocate', 'heli']) assert.ok(html.includes(`ng-if="tab === '${id}'`), id)
  for (const action of ['cancelPay(); buyParts()', 'revertParts()', 'cancelPay(); buyCar()', 'revertCar()', 'requestRepairQuote()', 'repairVehicle()',
    'newGame()', 'cancelNewGame()', 'deliverJob()', 'refuel()', 'abandonJob()', 'takeJob(j)', 'claimInsurance()', 'teleportToResume()', 'startHere()']) {
    assert.ok(html.includes(`ng-click="${action}"`), action)
  }
  assert.ok(html.includes('GeoNames'), 'GeoNames credit')
})
test('the Tips tab is gone and shipping has its own Relocate tab', () => {
  const a = app()
  assert.deepEqual([...a.scope.tabs.map(t => t.id)], ['insurance', 'route', 'town', 'garage', 'relocate', 'heli', 'plane', 'rocket', 'home', 'tour', 'streetview', 'radio', 'stickman_gps', 'mayday', 'race', 'trials'])
  assert.ok(!html.includes(`tab === 'tips'`), 'no Tips tab')
  const garage = html.slice(html.indexOf(`ng-if="tab === 'garage'"`), html.indexOf(`ng-if="tab === 'relocate'"`))
  const shipping = html.slice(html.indexOf(`ng-if="tab === 'relocate'"`))
  for (const card of ['Sponsored:', 'Where to?', 'ON THE LOADING DOCK', 'bookOffer()', 'openBigMap()', 'cancelShipping()']) {
    assert.ok(shipping.includes(card), card); assert.ok(!garage.includes(card), card + ' not on the Garage tab')
  }
  a.state({ state: 'READY', arrived: true, shipping: { booking: { name: 'La Paz' } } })
  assert.equal(a.scope.tabAlert('relocate'), true, 'a booking marks the Relocate tab')
  assert.equal(a.scope.tabAlert('garage'), false, 'and not the Garage tab')
  const start = html.slice(0, html.indexOf('role="tabpanel"'))
  assert.ok(start.includes('GeoNames'), 'credit on the start page')
  for (const gone of ['addTestMoney', 'test money', 'testContracts', 'testTeleport']) assert.ok(!html.includes(gone), gone + ' is gone')
})
test('the start page opens once on a new game, and again after the next new game', () => {
  const a = app()
  a.state({ state: 'READY', mode: 'start', playerName: 'Sam' })
  assert.equal(a.scope.intro.open, true, 'opens on a new game')
  assert.equal(a.scope.intro.name, 'Sam', 'with the saved name filled in')
  a.scope.closeIntro()
  assert.equal(a.scope.intro.open, false)
  a.state({ state: 'READY', mode: 'start', playerName: 'Sam' })
  assert.equal(a.scope.intro.open, false, 'stays closed')
  a.state({ state: 'READY', mode: 'resume' }); a.state({ state: 'READY', mode: 'start' })
  assert.equal(a.scope.intro.open, true, 'opens after another new game')
  const b = app()
  b.state({ state: 'READY', mode: 'resume' })
  assert.equal(b.scope.intro.open, true, 'opens on loading a save, to show the way back')
  assert.equal(b.scope.returning({ mode: 'resume', arrived: false, resume: {} }), true)
  b.scope.closeIntro(); b.state({ state: 'READY', mode: 'resume' })
  assert.equal(b.scope.intro.open, false, 'Continue closes it')
  b.state({ state: 'READY', mode: 'resume', arrived: true })
  assert.equal(b.scope.intro.open, false, 'not shown again once back at the save')
  assert.equal(b.scope.returning(b.scope.data), false)
  b.scope.openIntro()
  assert.equal(b.scope.intro.open, true, 'opens from the Profile button')
  b.scope.closeIntro(); b.state({ state: 'READY', mode: 'resume', arrived: false })
  assert.equal(b.scope.intro.open, true, 'opens again on the next load')
  assert.ok(html.includes("firstLaunch(data) ? 'Choose my start on the map' : 'Back to the road'"), 'Back to the road, except on a brand new game')
  assert.ok(html.includes('ng-click="openIntro()"'), 'Profile button')
})
test('starting over lives on the start page behind a confirm, and closing the page cancels it', () => {
  const a = app()
  a.state({ state: 'READY', mode: 'start', arrived: false, newGameAllowed: true })
  assert.equal(a.scope.firstLaunch(a.scope.data), true, 'nothing to start over before reaching the start town')
  a.state({ state: 'READY', mode: 'resume', arrived: true, newGameAllowed: true })
  assert.equal(a.scope.firstLaunch(a.scope.data), false)
  let count = a.commands.length
  a.scope.cancelNewGame()
  assert.equal(a.commands.length, count, 'nothing to cancel until it asks to confirm')
  a.scope.openIntro(); a.scope.closeIntro()
  assert.equal(a.commands.length, count, 'closing the page sends nothing when not asking')
  a.state({ state: 'READY', mode: 'resume', arrived: true, newGameAllowed: true, newGameArmed: true })
  a.scope.cancelNewGame()
  assert.equal(a.commands.at(-1), fixed('cancelNewGame()'), 'Keep my game')
  a.scope.openIntro(); count = a.commands.length; a.scope.closeIntro()
  assert.equal(a.commands.at(-1), fixed('cancelNewGame()'), 'closing the page keeps the game')
  assert.ok(a.commands.length > count)
  assert.ok(html.indexOf('ng-click="newGame()"') < html.indexOf('role="tabpanel"'), 'it is on the start page')
})
test('closing the parts menu or the map keeps the tab and does not reopen the start page', () => {
  const a = app()
  a.state({ state: 'READY', mode: 'start', playerName: 'Sam' })
  a.scope.closeIntro(); a.scope.setTab('garage')
  a.remount(); a.state({ state: 'READY', mode: 'start', playerName: 'Sam' })
  assert.equal(a.scope.intro.open, false, 'start page stays closed')
  assert.equal(a.scope.tab, 'garage', 'same tab as before')
  a.state({ state: 'READY', mode: 'start', town: {} }); a.scope.setTab('relocate')
  a.remount(); a.state({ state: 'READY', mode: 'start', town: {} })
  assert.equal(a.scope.tab, 'relocate', 'a town already there does not open the Town tab again')
  a.scope.openIntro(); a.scope.intro.name = 'Al'
  a.remount(); a.state({ state: 'READY', mode: 'start', town: {} })
  assert.equal(a.scope.intro.open, true, 'a start page left open stays open')
  assert.equal(a.scope.intro.name, 'Al', 'with what was typed')
  a.scope.closeIntro(); a.state({ state: 'READY', mode: 'resume' }); a.remount(); a.state({ state: 'READY', mode: 'start' })
  assert.equal(a.scope.intro.open, true, 'a new game still opens it')
})
test('the name is cleaned, kept short and only sent when it changed', () => {
  const a = app()
  a.state({ state: 'READY', mode: 'start', playerName: 'Sam' })
  a.scope.intro.name = 'Sam'
  let count = a.commands.length
  a.scope.closeIntro()
  assert.equal(a.commands.filter(c => c.includes('setPlayerName')).length, 0, 'unchanged name not sent')
  a.scope.openIntro(); a.scope.intro.name = '  Zoë   O\'Neil "); x() '
  a.scope.closeIntro()
  assert.equal(a.commands.at(-1), fixed('setPlayerName("Zoë O\'Neil x")'), 'quotes and brackets taken out')
  assert.equal(a.scope.cleanName('A'.repeat(30)).length, 20, 'at most 20 letters')
  assert.equal(a.scope.cleanName('\\"\n\t'), '', 'no quotes, backslashes or control characters')
  a.state({ state: 'READY', mode: 'start', playerName: 'Sam' }); a.scope.openIntro(); a.scope.intro.name = ''
  count = a.commands.length; a.scope.closeIntro()
  assert.equal(a.commands[count], fixed('setPlayerName("")'), 'an empty box clears the name')
})
test('typing in a text box turns the game keys off, so it does not drive the car', () => {
  const a = app()
  a.scope.typing(true)
  assert.equal(a.commands.at(-1), 'if setCEFTyping then setCEFTyping(true) end')
  const count = a.commands.length
  a.scope.typing(true)
  assert.equal(a.commands.length, count, 'sent once')
  a.handlers.$destroy()
  assert.ok(a.commands.includes('if setCEFTyping then setCEFTyping(false) end'), 'keys back on when the HUD closes')
  for (const box of ['intro.name', 'ship.coords']) {
    assert.match(html, new RegExp(`ng-model="${box.replace('.', '\\.')}" [^>]*ng-focus="typing\\(true\\)" ng-blur="typing\\(false\\)"`), box)
  }
})
test('a changed name lights up Save', () => {
  const a = app()
  assert.equal(a.scope.unsaved({ nameUnsaved: true }), true)
  assert.equal(a.scope.unsaved({ nameUnsaved: false }), false)
})
test('With only the boot, the Town tab and the start steps say to fit cargo boxes', () => {
  const a = app()
  const town = townList
  const hint = town.slice(town.indexOf('ng-if="data.space.boot"'), town.indexOf('aria-label="Distance"'))
  assert.ok(hint.includes('rear seat slot') && hint.includes('ng-click="openPartsMenu()"'), 'a boot-only hint with Buy parts')
  const radiator = a.scope.introSteps.findIndex(s => s.includes('radiator'))
  assert.match(a.scope.introSteps[radiator + 1], /cargo boxes.*rear seat slot/, 'cargo boxes come right after the radiator')
})
test('Refuel sits on the Garage tab, and the Town tab has no cargo slots card', () => {
  const a = app()
  const town = townPane
  const garage = html.slice(html.indexOf("tab === 'garage'"), html.indexOf("tab === 'relocate'"))
  assert.ok(!town.includes('ng-click="refuel()"') && garage.includes('ng-click="refuel()"'), 'Refuel moved to the Garage tab')
  assert.ok(garage.includes('{{data.fuelFeedback}}'), 'refuel messages show by the button')
  assert.ok(!html.includes('Cargo slots') && !html.includes('Buy more cargo space'), 'the cargo slots card is gone')
  assert.equal(a.scope.cargoRoom, undefined)
  assert.ok(garage.includes('ng-click="openPartsMenu()"'), 'Buy parts still opens the parts menu')
  a.scope.openPartsMenu()
  assert.match(a.commands.at(-1), /core_vehicles\.openPartsSelectorUI\(\)/)
  assert.match(a.commands.at(-1), /menu\.vehicleconfig\.parts/)
  assert.match(a.commands.at(-2), /earthFreight_core\.partsMenuOpening\(\)/, 'Lua notes the camera before the menu opens')
})
test('the dash sits in the corner and the desk opens in the middle of the screen, closed after a rebuild or a restart', () => {
  const a = app()
  assert.equal(a.scope.desk.open, false, 'starts with only the dash')
  a.state({ state: 'READY', mode: 'free' })
  a.scope.openDesk()
  assert.equal(a.scope.desk.open, true)
  assert.equal(a.remount().scope.desk.open, true, 'kept when BeamNG rebuilds the app, as when the parts menu closes')
  a.scope.closeDesk()
  assert.equal(a.scope.desk.open, false)
  a.scope.openDesk('garage')
  assert.equal(a.scope.tab, 'garage', 'opens on a tab')
  a.scope.deskBackdrop({ target: 1, currentTarget: 2 }); assert.equal(a.scope.desk.open, true, 'a click inside keeps it open')
  a.scope.deskBackdrop({ target: 1, currentTarget: 1 }); assert.equal(a.scope.desk.open, false, 'a click outside closes it')
  assert.ok(html.includes('class="ef-dash"') && html.includes('ng-click="openDesk()"'), 'the dash has a Desk button')
  assert.ok(desk.includes('ng-click="closeDesk()"') && desk.includes('ng-click="setPage(p)"'), 'the desk closes, and has its pages down the side')
  assert.ok(html.indexOf('class="ef-dash"') < html.indexOf('class="ef-start"'), 'the dash is in the app box')
  assert.ok(!html.includes('setMinimised') && !html.includes('hud.minimised'), 'no minimise any more')
})
test('the app box always shrinks to the dash, so no empty outline is left behind', () => {
  const box = { style: { width: '380px', height: '620px' } }
  const a = app(undefined, [{ parentElement: box }])
  assert.deepEqual(box.style, { width: 'auto', height: 'auto' }, 'shrinks to the dash')
  a.remount()
  assert.deepEqual(box.style, { width: 'auto', height: 'auto' }, 'still small after BeamNG rebuilds the app')
  a.scope.openDesk()
  assert.deepEqual(box.style, { width: 'auto', height: 'auto' }, 'the desk has its own window')
  a.handlers.$destroy()
  assert.deepEqual(box.style, { width: '380px', height: '620px' }, 'a removed app hands its box back full size')
})
test('the dash lights its dot for anything waiting, and the desk opens only for a bill or a crash', () => {
  const a = app()
  a.state({ state: 'READY', mode: 'free' })
  assert.equal(a.scope.hudAlert(), '')
  a.state({ state: 'READY', mode: 'free', shortages: [{ id: 'x', town: 'Sallanches', pays: 2, good: 'Water', secondsLeft: 400 }] })
  assert.equal(a.scope.hudAlert(), 'waiting'); assert.equal(a.scope.desk.open, false, 'a shortage only lights the dot')
  assert.equal(a.scope.dashAlert().title, 'Shortage:', 'and shows on the dash'); assert.match(a.scope.dashAlert().text, /Sallanches pays/)
  a.state({ state: 'READY', mode: 'free', town: { jobs: [{ allowed: true }] } })
  assert.equal(a.scope.hudAlert(), 'waiting'); assert.equal(a.scope.desk.open, false, 'arriving in a town only lights the dot')
  a.state({ state: 'READY', mode: 'free', flash: { kind: 'cancelled', title: 'x', text: 'y' } })
  assert.equal(a.scope.hudAlert(), 'bad'); assert.equal(a.scope.desk.open, false)
  assert.equal(a.scope.notice(a.scope.data).flash, true, 'news shows as a card in the middle of the screen')
  a.state({ state: 'READY', mode: 'free', insurance: { allowed: true } })
  assert.equal(a.scope.desk.open, true, 'an insurance offer opens it'); assert.equal(a.scope.tab, 'garage')
  assert.equal(a.scope.dashAlert().tab, 'garage')
  for (const extra of [{ partsChange: {} }, { carChange: {} }]) {
    a.state({ state: 'READY', mode: 'free' }); a.scope.closeDesk()
    a.state({ state: 'READY', mode: 'free', ...extra })
    assert.equal(a.scope.desk.open, true, Object.keys(extra)[0] + ' opens it')
  }
  a.state({ state: 'READY', mode: 'free' }); a.scope.closeDesk()
  a.state({ state: 'READY', mode: 'free', stranded: {} })
  assert.equal(a.scope.desk.open, false, 'stranded: its card shows under the dash instead')
  assert.ok(corner.includes('ng-if="data.stranded"'), 'the stranded card is under the dash')
  a.state({ state: 'READY', mode: 'start' })
  assert.equal(a.scope.intro.open, true, 'the start page opens')
})
test('the Garage tab shop has Parts counter, Trailer Yard, Used lot and Car yard tiles, and no shortcut keys are shown', () => {
  const a = app()
  const garage = html.slice(html.indexOf("tab === 'garage'"), html.indexOf("tab === 'relocate'"))
  const card = garage.indexOf('ng-if="!data.carChange && !data.partsChange && !data.usedCars && !data.carYard" class="ef-gpanel ef-gfull"')
  const inside = garage.slice(card, garage.indexOf('class="ef-gpanel ef-hitch"'))
  assert.ok(card > 0, 'the shop is on the Garage tab')
  assert.ok(inside.includes('ng-click="openPartsMenu()"') && inside.includes('<b>Parts counter</b><small>Buy parts'), 'Parts counter buys parts')
  assert.ok(inside.includes('ng-click="openTrailerYard()"') && inside.includes('<b>Trailer Yard</b>'))
  assert.doesNotMatch(inside, /openCarMenu|Dealership/)
  assert.ok(inside.includes('ng-click="openUsedCars(true)"') && inside.includes('<b>Used lot</b>'), 'Used lot shows second-hand cars')
  assert.ok(inside.includes('ng-click="openCarYard(true)"') && inside.includes('<b>Car yard</b>'), 'Car yard shows every car by licence')
  assert.doesNotMatch(html, /Ctrl\+[WE]/)
  assert.equal(a.scope.openCarMenu, undefined)
})
test('Trailer Yard only reviews available stock and changing yards cancels licence confirmation', () => {
  const a = app()
  a.scope.openTrailerYard()
  assert.match(a.commands.at(-1), /openTrailerYard\(\)/)
  a.scope.data.carYard = { trailerYard: true, trailers: [{}], problem: 'Stop' }
  const n = a.commands.length
  a.scope.reviewYardTrailer(1)
  a.scope.data.carYard.problem = null
  a.scope.reviewYardTrailer(2)
  assert.equal(a.commands.length, n)
  a.scope.reviewYardTrailer(1)
  assert.match(a.commands.at(-1), /reviewYardTrailer\(1\)/)
  a.scope.askToPay('licence', 100)
  a.scope.pickDealer({ id: 'hr' })
  assert.equal(a.scope.isConfirming('licence', 100), false)
  assert.match(html, /cancelPay\(\); buyLicence\(\)/)
})

test('the Car yard opens, picks a dealership and buys only a car that is allowed', () => {
  const a = app()
  a.scope.openCarYard(true)
  assert.match(a.commands.at(-1), /openCarYard\(true\)/)
  const count = a.commands.length
  a.scope.buyYardCar({ index: 3, allowed: false })
  assert.equal(a.commands.length, count, 'a locked car is not asked for')
  a.scope.buyYardCar({ index: 3, allowed: true })
  assert.match(a.commands.at(-1), /buyYardCar\(3\)/, 'an allowed one is')
  const yard = { dealers: [{ id: 'l_budget' }, { id: 'c_budget', mine: true }, { id: 'lc' }] }
  assert.equal(a.scope.yardDealer(yard).id, 'c_budget', 'it starts on the first lot of the licence held')
  a.scope.pickDealer(yard.dealers[2])
  assert.equal(a.scope.yardDealer(yard).id, 'lc', 'and shows the dealership picked')
})
test('the Aircraft yard opens, sells the Pilot licence and brings out only an aircraft that is allowed', () => {
  const a = app()
  assert.ok(html.includes('ng-click="openAircraftYard()" ng-disabled="data.garageLocked"') && html.includes('<b>Aircraft yard</b>'), 'its own tile in the shop')
  a.scope.openAircraftYard()
  assert.match(a.commands.at(-1), /openAircraftYard\(\)/)
  a.scope.data.carYard = { aircraftYard: true, pilot: { held: false, canBuy: false, price: 50000 }, aircraft: [] }
  const n = a.commands.length
  a.scope.buyPilotLicence(); a.scope.buyAircraft({ index: 1, allowed: false })
  assert.equal(a.commands.length, n, 'nothing without the money or the licence')
  a.scope.data.carYard.pilot.canBuy = true
  a.scope.buyPilotLicence()
  assert.match(a.commands.at(-1), /buyPilotLicence\(\)/)
  a.scope.buyAircraft({ index: 1, allowed: true })
  assert.match(a.commands.at(-1), /buyAircraft\(1\)/)
})
test('a dangerous contract shows on the board and teleports to its start only when Lua allows it', () => {
  assert.match(html, /Dangerous contract/)
  assert.match(html, /ng-click="teleportToContract\(\)"/)
  const a = app()
  const contract = { name: 'Death Road', started: false, start: { latitude: -16.287, longitude: -67.815 }, insurance: 4000 }
  a.state({ state: 'READY', load: { contract, drop: { delivery: { allowed: false } } } })
  let count = a.commands.length
  a.scope.teleportToContract()
  assert.equal(a.commands.length, count, 'refused when not allowed')
  a.state({ state: 'READY', load: { contract: { ...contract, teleportAllowed: true }, drop: { delivery: { allowed: false } } } })
  a.scope.teleportToContract()
  assert.equal(a.commands.at(-1), fixed('teleportToContract()'))
  assert.equal(a.scope.coordinates(contract.start), '-16.28700000, -67.81500000')
})
test('a relocation booking is a ticket with Copy and Teleport, sent only when Lua allows it', () => {
  const ticket = html.slice(html.indexOf('class="ef-ticket"'), html.indexOf('ON THE LOADING DOCK'))
  assert.ok(ticket.includes('ng-click="copyCoordinates(data.shipping.booking)"') && ticket.includes('ng-click="teleportToBooking()"'), 'Copy and Teleport on the ticket')
  const a = app()
  const booking = { name: 'Coroico', region: 'Death Road', fee: 300, latitude: -16.19, longitude: -67.73 }
  a.state({ state: 'READY', arrived: true, shipping: { booking } })
  const count = a.commands.length
  a.scope.teleportToBooking()
  assert.equal(a.commands.length, count, 'refused when not allowed')
  a.state({ state: 'READY', arrived: true, shipping: { booking: { ...booking, teleportAllowed: true } } })
  a.scope.teleportToBooking()
  assert.equal(a.commands.at(-1), fixed('teleportToBooking()'))
})
test('the HUD has no select box: BeamNG does not open its list', () => {
  assert.doesNotMatch(html, /<select/)
})
test('the parts bill box shows over the parts menu until closed, paid or the menu closes', () => {
  const a = app()
  const bill = { open: true, serial: 3, total: 'Parts bill so far: $600', detail: 'Parts $600, repair $0.', hint: 'Pay or undo on the Garage tab.' }
  const box = () => a.document.body.children[0]
  const words = el => [el.textContent, ...el.children.map(words)].join(' ')
  const text = () => words(box())
  a.handlers.$destroy() // the parts menu hides the HUD; the box does not need it
  a.root.EarthFreightPartsBill({}, bill)
  assert.equal(a.document.body.children.length, 1, 'box shown')
  assert.match(text(), /Parts bill so far: \$600/); assert.match(text(), /Parts \$600, repair \$0\./)
  assert.equal(a.commands.at(-1), fixed('partsBillShown(3)'), 'tells Lua it showed')
  a.root.EarthFreightPartsBill({}, { ...bill, serial: 4, total: 'Parts bill so far: $1,500', money: 'You have $100.', short: 'You are $1,400 short.' })
  assert.equal(a.document.body.children.length, 1, 'a new bill replaces the box')
  assert.match(text(), /\$1,400 short/); assert.match(text(), /You have \$100\./, 'shows the money the player has')
  box().children[0].onclick()
  assert.equal(a.document.body.children.length, 0, 'Close closes it')
  a.root.EarthFreightPartsBill({}, { ...bill, serial: 5, cost: 1500, payAllowed: true,
    lines: [{ label: '+ Cargo Load Box L', amount: '$1,500' }, { label: '- Cargo Load Box M (sold back)', amount: '-$180' }] })
  assert.match(text(), /\+ Cargo Load Box L \$1,500/, 'lists each part with its price'); assert.match(text(), /sold back\) -\$180/)
  assert.doesNotMatch(text(), /Parts \$600, repair/, 'the list replaces the split')
  const buttons = () => box().children.flatMap(c => c.tag === 'button' ? [c] : c.children.filter(b => b.tag === 'button'))
  const pay = buttons().find(c => /^Pay/.test(c.textContent))
  assert.equal(pay.textContent, 'Pay $1,500')
  const sent = a.commands.length
  pay.onclick()
  assert.equal(pay.textContent, 'Yes, pay $1,500', 'asks once more'); assert.equal(a.commands.length, sent, 'nothing paid yet')
  pay.onclick()
  assert.equal(a.commands.at(-1), fixed('payPartsBill(5)'), 'pays this bill')
  a.root.EarthFreightPartsBill({}, { ...bill, serial: 6, cost: 1500, payAllowed: false })
  assert.ok(!buttons().some(c => /^Pay/.test(c.textContent)), 'no Pay button when Lua does not allow it')
  const undo = buttons().find(c => c.textContent === 'Undo and leave')
  assert.ok(undo, 'Undo and leave is there even when the player cannot pay')
  undo.onclick()
  assert.equal(a.commands.at(-1), fixed('undoPartsBill(6)'), 'one click undoes this bill')
  a.root.EarthFreightPartsBill({}, { open: false })
  assert.equal(a.document.body.children.length, 0, 'paid or undone closes it')
  a.root.EarthFreightPartsBill({}, bill)
  a.remount()
  assert.equal(a.document.body.children.length, 0, 'the menu closing, which builds the HUD again, closes it')
  a.root.EarthFreightPartsBill({}, { ...bill, serial: 'x); os.exit(' })
  assert.notEqual(a.commands.at(-1), fixed('partsBillShown(NaN)'), 'only a plain number goes back to Lua')
  assert.doesNotMatch(a.commands.at(-1), /os\.exit/)
})

test('the Heli tab hires, goes back to the car, and opens when a hire starts', () => {
  const a = app()
  const heli = html.slice(html.indexOf(`ng-if="tab === 'heli' || tab === 'plane' || tab === 'rocket'"`))
  for (const part of ['ng-click="hireHeli()"', 'ng-click="backToCar()"', 'ng-click="openHeliMod()"', 'Needs the {{data.heli.modName}} mod']) {
    assert.ok(heli.includes(part), part)
  }
  a.state({ state: 'READY', arrived: true, heli: { installed: true, hireAllowed: false } })
  a.scope.hireHeli()
  assert.ok(!a.commands.some(c => c.includes('hireHeli')), 'nothing sent while hiring is not allowed')
  a.state({ state: 'READY', arrived: true, heli: { installed: true, hireAllowed: true } })
  a.scope.hireHeli()
  assert.ok(a.commands.includes(fixed('hireHeli()')), 'hire sent')
  a.scope.setTab('route')
  a.state({ state: 'READY', arrived: true, heli: { hired: { stage: 'flying', backAllowed: true, car: {} } } })
  assert.equal(a.scope.tab, 'heli', 'a hire opens the Heli tab')
  a.scope.backToCar()
  assert.ok(a.commands.includes(fixed('backToCar()')), 'back to the car sent')
  assert.equal(a.scope.tabAlert('heli'), false)
  a.state({ state: 'READY', arrived: true, heli: { hired: { stage: 'flying', car: {} } }, beacon: { pickup: {} } })
  assert.equal(a.scope.tabAlert('heli'), true, 'a beacon found in flight marks the tab')
  assert.ok(heli.includes('Towns around you') && heli.includes('Jobs from {{data.heli.hired.here.name}}'), 'scouting: towns and a board')
  assert.ok(!heli.includes('data.heli.hired.load'), 'no loads any more')
  a.state({ state: 'READY', arrived: true, heli: { modPage: 'https://www.beamng.com/threads/x.1/' } })
  a.scope.openHeliMod()
  assert.ok(a.commands.some(c => c.includes('openWebBrowser("https://www.beamng.com/threads/x.1/")')), 'the mod page opens')
  assert.ok(corner.includes('Heli hired.'), 'the card under the dash says a heli is hired')
})

test('a signal beacon shows in the middle of the screen, closes by itself, and is picked up or ignored', () => {
  const a = readyApp()
  a.root.EarthFreightBeacon({}, { title: 'SIGNAL BEACON PICKED UP', text: 'Coordinates for a job.' })
  const box = a.document.body.children[0]
  assert.ok(box, 'box shown'); assert.equal(box.children[0].textContent, 'SIGNAL BEACON PICKED UP')
  assert.equal(a.timeouts.at(-1).ms, 10000, 'closes after 10 seconds')
  a.timeouts.at(-1).fn()
  assert.equal(a.document.body.children.length, 0, 'closed by itself')
  a.root.EarthFreightBeacon({}, { title: 'X', text: 'Y' })
  a.document.body.children[0].onclick()
  assert.equal(a.document.body.children.length, 0, 'a click closes it')
  const count = a.commands.length
  a.state({ state: 'READY', beacon: { pickUpAllowed: false } }); a.scope.pickUpBeacon()
  assert.equal(a.commands.length, count, 'no pickup until Lua allows it')
  a.state({ state: 'READY', beacon: { pickUpAllowed: true } }); a.scope.pickUpBeacon()
  assert.equal(a.commands.at(-1), fixed('pickUpBeacon()'))
  assert.equal(a.scope.tabAlert('route'), true, 'the Route tab is marked at the beacon')
  a.scope.ignoreBeacon(); assert.equal(a.commands.at(-1), fixed('ignoreBeacon()'))
  for (const part of ['ng-click="pickUpBeacon()"', 'ng-click="ignoreBeacon()"', 'copyCoordinates(data.beacon.pickup)', "Don't ask questions"]) {
    assert.ok(corner.includes(part), part)
  }
  a.state({ state: 'READY', beacon: { inZone: true, pickUpAllowed: true, pay: 9000 } })
  assert.equal(a.scope.bigAction().label, 'Pick it up \u00b7 $9,000', 'the big button in the middle picks it up')
  a.scope.runBigAction(); assert.equal(a.commands.at(-1), fixed('pickUpBeacon()'))
})
test('the Distance filter sends its band to Lua, and is kept after a rebuild or a restart', () => {
  const saved = {}
  const storage = { getItem: k => (k in saved ? saved[k] : null), setItem: (k, v) => { saved[k] = String(v) } }
  const a = app(storage)
  assert.equal(a.scope.jobDistance(), 'any', 'starts at Any')
  a.scope.setJobDistance('long')
  assert.equal(a.commands.at(-1), fixed("setJobDistance('long')"))
  assert.equal(a.scope.jobDistance(), 'long')
  const sent = a.commands.length
  a.scope.setJobDistance("x'); os.exit() --")
  assert.equal(a.commands.length, sent, 'only the four choices are sent')
  a.state({ state: 'READY', town: { distance: 'long', jobs: [] } })
  assert.deepEqual(a.commands.slice(sent), [fixed("setFreightPanel('')")],
    'the first snapshot synchronises panel state without resending the agreed filter')
  assert.equal(a.remount().scope.jobDistance(), 'long', 'kept when BeamNG rebuilds the app')
  const b = app(storage)
  assert.equal(b.scope.jobDistance(), 'long', 'kept after the game restarts')
  b.state({ state: 'READY', town: { distance: 'any', jobs: [] } })
  assert.equal(b.commands.at(-1), fixed("setJobDistance('long')"), 'sent again when Lua has forgotten it')
  assert.equal(app().scope.jobDistance(), 'any', 'Any without storage')
  assert.equal(b.scope.hasOutside([{ outside: true }]), true)
  assert.equal(b.scope.hasOutside([{}]), false)
  assert.ok(html.includes('ng-click="setJobDistance(o.id)"') && html.includes('j.outside'), 'the Town tab shows the filter and marks jobs outside it')
})
test('distances follow BeamNG\'s Units setting, with no switch of our own', () => {
  const saved = { 'earthFreight.units': 'mi' }
  const storage = { getItem: k => (k in saved ? saved[k] : null), setItem: (k, v) => { saved[k] = String(v) } }
  const a = app(storage)
  const s = a.scope
  assert.equal(s.units(), 'km', 'kilometres by default, whatever an old km | mi switch left behind')
  assert.equal(s.setUnits, undefined, 'the old switch is gone')
  assert.ok(!a.commands.some(c => c.includes('setUnits')), 'nothing sent about units')
  assert.equal(s.dist(12345), '12.3 km')
  assert.equal(s.distKm(1204), '1,204 km')
  assert.equal(s.distance(850), '850 m')
  assert.equal(s.short(30), '30 m')
  assert.equal(s.speed(80), '80 km/h')
  assert.equal(s.helpLine('Short jobs are up to 8 km, medium 8 to 13 km.'), 'Short jobs are up to 8 km, medium 8 to 13 km.')
  a.state({ state: 'READY', measurements: { distance: 'mi' }, rules: { a: 5, b: 10, c: 80 } })
  assert.equal(s.units(), 'mi', 'BeamNG set to imperial')
  assert.equal(s.dist(16093.44), '10.0 mi')
  assert.equal(s.km(16093.44), '10.0', 'the bare number, as on the Nearby list')
  assert.equal(s.distKm(1204), '748 mi')
  assert.equal(s.distKm(12.5, 1), '7.8 mi')
  assert.equal(s.distance(100), '330 ft', 'close by in feet')
  assert.equal(s.distance(5000), '3.1 mi')
  assert.equal(s.short(30), '98 ft')
  assert.equal(s.speed(80), '50 mph')
  assert.equal(s.distanceTitle('medium'), '5 to 8.1 mi')
  assert.equal(s.helpLine('Long hauls {a} to {b} km, at {c} km/h. $0.50 a km.'), 'Long hauls 3.1 to 6.2 mi, at 50 mph. $0.50 a km.')
  assert.equal(s.helpLine('Stop within 50 m of it.'), 'Stop within 164 ft of it.')
  a.state({ state: 'READY' })
  assert.equal(s.units(), 'mi', 'an update without the setting keeps it')
  a.state({ state: 'READY', measurements: { distance: 'km' } })
  assert.equal(s.units(), 'km', 'back to metric')
  a.state({ state: 'READY', measurements: {} })
  assert.equal(s.units(), 'km', 'no length setting: kilometres')
  assert.equal((html.match(/setUnits/g) || []).length, 0, 'no km | mi control on the HUD')
  assert.ok(!/\}\} km\b(?!\/)/.test(html.replace(/\{\{unitsText\([^}]*\}\}/g, '')), 'no distance on the HUD is written in km by hand')
})
test('conflicting HUD distance filters settle and follow the next explicit selection', () => {
  const saved = { 'earthFreight.jobDistance': 'any' }
  const storage = { getItem: k => saved[k] ?? null, setItem: (k, v) => { saved[k] = String(v) } }
  const a = app(storage)
  saved['earthFreight.jobDistance'] = 'long'
  const b = app(storage)
  const apps = [a, b]
  const commands = () => apps.flatMap(a => a.commands.splice(0)).filter(c => c.includes('setJobDistance('))
  commands()
  let distance = 'any'
  const sent = []
  for (let i = 0; i < 8; i++) {
    for (const a of apps) a.state({ state: 'READY', town: { distance, jobs: [] } })
    const updates = commands()
    sent.push(...updates)
    for (const command of updates) distance = command.match(/setJobDistance\('([a-z]+)'\)/)[1]
  }
  assert.deepEqual(sent, [fixed("setJobDistance('long')")], 'restore once, without Any/Long feedback')
  assert.equal(a.scope.jobDistance(), 'long', 'the highlighted filter follows the board')
  assert.equal(b.scope.jobDistance(), 'long')
  a.scope.setJobDistance('any')
  assert.deepEqual(commands(), [fixed("setJobDistance('any')")])
  for (const a of apps) a.state({ state: 'READY', town: { distance: 'any', jobs: [] } })
  assert.deepEqual(commands(), [], 'the other HUD does not undo the click')
  assert.equal(a.scope.jobDistance(), 'any')
  assert.equal(b.scope.jobDistance(), 'any')
  assert.equal(saved['earthFreight.jobDistance'], 'any', 'the explicit choice is saved')
})

test('distance restoration waits for a valid board and does not retry stale updates', () => {
  const a = app({ getItem: k => k === 'earthFreight.jobDistance' ? 'long' : null, setItem() {} })
  const commands = () => a.commands.filter(c => c.includes('setJobDistance('))
  a.state({ state: 'READY' })
  a.state({ state: 'READY', town: { distance: "x'); os.exit() --" } })
  assert.deepEqual(commands(), [], 'missing and invalid filters do not consume restoration')
  a.state({ state: 'READY', town: { distance: 'any' } })
  a.state({ state: 'READY', town: { distance: 'any' } })
  a.state({ state: 'READY', town: { distance: 'any' } })
  assert.deepEqual(commands(), [fixed("setJobDistance('long')")], 'only one restore is sent')
  assert.equal(a.scope.jobDistance(), 'any', 'later snapshots remain authoritative')
  a.remount().state({ state: 'READY', town: { distance: 'long' } })
  assert.equal(a.scope.jobDistance(), 'long')
})

test('a rebuilt HUD reads the latest saved filter, with a fallback when storage is unavailable', () => {
  const saved = { 'earthFreight.jobDistance': 'long' }
  const a = app({ getItem: k => saved[k] ?? null, setItem: (k, v) => { saved[k] = String(v) } })
  assert.equal(a.scope.jobDistance(), 'long')
  saved['earthFreight.jobDistance'] = 'medium'
  assert.equal(a.remount().scope.jobDistance(), 'medium', 'another menu may have changed the preference')
  a.state({ state: 'READY', town: { distance: 'any' } })
  assert.equal(a.commands.at(-1), fixed("setJobDistance('medium')"))
  const b = app({ getItem() { throw new Error('unavailable') }, setItem() { throw new Error('unavailable') } })
  b.scope.setJobDistance('short')
  b.state({ state: 'READY', town: { distance: 'short' } })
  assert.equal(b.remount().scope.jobDistance(), 'short', 'the in-memory choice still survives a rebuild')
})

test('arriving at the drop-off chimes once, the dash flashes and the big button delivers', () => {
  const a = app()
  a.state({ state: 'READY', mode: 'free', arrived: true })
  assert.equal(a.scope.chimes(), 0)
  a.state({ state: 'READY', mode: 'free', arrived: true, town: { jobs: [], delivery: { allowed: false, problem: 'Stop the car to deliver.' } } })
  assert.equal(a.scope.chimes(), 0, 'not while still moving')
  const there = { state: 'READY', mode: 'free', arrived: true, town: { jobs: [], delivery: { allowed: true } } }
  a.state(there)
  assert.equal(a.scope.chimes(), 1, 'stopped at the drop-off: one chime')
  assert.equal(a.scope.atDestination(), true, 'the button flashes')
  assert.equal(a.scope.desk.open, false, 'and the desk stays closed')
  assert.equal(a.scope.bigAction().label, 'Deliver \u00b7 $0', 'the big button in the middle of the screen delivers')
  a.scope.runBigAction(); assert.equal(a.commands.at(-1), fixed('deliverJob()'))
  a.state(there); a.remount().state(there)
  assert.equal(a.scope.chimes(), 1, 'only once, even after the HUD is rebuilt')
  a.state({ state: 'READY', mode: 'free', arrived: true, town: { jobs: [] } })
  assert.equal(a.scope.atDestination(), false, 'delivered: no more flashing')
  a.state({ state: 'READY', mode: 'free', arrived: true, load: { drop: { delivery: { allowed: true } } } })
  assert.equal(a.scope.chimes(), 2, 'an off-road drop chimes too')
  a.state({ state: 'READY', mode: 'free', arrived: true })
  a.state({ state: 'READY', mode: 'free', arrived: true, beacon: { pickUpAllowed: true } })
  assert.equal(a.scope.chimes(), 3, 'and a beacon ready to pick up')
  assert.ok(html.includes(`ng-class="{'ef-arrive': atDestination(data)}"`) && html.includes('@keyframes efArrive'), 'the dash flashes')
  assert.ok(html.includes('ng-click="runBigAction()"'), 'the big button')
})
test('the Nearby list shows each town\'s direction and sets the GPS only when Lua allows it', () => {
  const a = app()
  a.state({ state: 'READY', arrived: true, gpsAllowed: false })
  a.scope.gpsToTown('gn123')
  assert.equal(a.commands.filter(c => c.includes('gpsToTown')).length, 0, 'not when Lua says no')
  a.state({ state: 'READY', arrived: true, gpsAllowed: true })
  a.scope.gpsToTown("gn1'); os.exit() --")
  assert.equal(a.commands.filter(c => c.includes('gpsToTown')).length, 0, 'only plain ids')
  a.scope.gpsToTown('gn123')
  assert.ok(a.commands.includes(fixed("gpsToTown('gn123')")), 'sends the town')
  assert.ok(html.includes('ng-click="gpsToTown(p.id)"') && html.includes('{{p.letters}}'), 'each row has its letters and a GPS button')
})
test('each town job and dangerous contract has a GPS button to see where it goes before taking it', () => {
  const a = app()
  a.state({ state: 'READY', arrived: true, gpsAllowed: true, town: { jobs: [{ id: 'food_gn1', toId: 'gn1' }] } })
  a.scope.gpsToTown('gn1')
  assert.ok(a.commands.includes(fixed("gpsToTown('gn1')")), 'sends the drop-off town')
  assert.equal(a.commands.filter(c => c.includes('takeJob')).length, 0, 'without taking the job')
  a.scope.gpsToContract('death_road')
  assert.ok(a.commands.includes(fixed("gpsToContract('death_road')")), 'a dangerous contract sends its road')
  assert.equal(html.split('ng-click="gpsJob(j, $event)"').length - 1, 2, 'on each job row, on the jobs board and the Town page')
  assert.equal(html.split('ng-if="!j.drop && !(j.contract && j.contract.special)" aria-label="Set the GPS').length - 1, 2, 'no button on off-road drops or the special delivery')
  const sent = a.commands.length
  a.scope.gpsJob({ id: 'drop_1', drop: true })
  a.scope.gpsJob({ id: 'x', contract: { id: 'death_road', special: true } })
  assert.equal(a.commands.length, sent, 'nothing for an off-road drop or the special delivery')
  let stopped = false
  a.scope.gpsJob({ id: 'route_ab12_food_cd34', network: true }, { stopPropagation: () => { stopped = true } })
  assert.equal(a.commands.at(-1), fixed("gpsToFreightDrop('route_ab12_food_cd34')"), 'a business job routes to its business')
  assert.ok(stopped, 'pressing GPS does not open or close the job')
  a.scope.gpsJob({ id: 'food_gn1', toId: 'gn1' })
  assert.equal(a.commands.at(-1), fixed("gpsToTown('gn1')"))
})

test('folding sections remember how the player left them, and open by themselves when they need the player', () => {
  const saved = {}
  const storage = { getItem: k => (k in saved ? saved[k] : null), setItem: (k, v) => { saved[k] = String(v) } }
  const a = app(storage)
  assert.equal(a.scope.isOpen('nearby'), true, 'Nearby starts open')
  assert.equal(a.scope.isOpen('repair'), false, 'the rest start closed')
  a.scope.toggle('nearby'); a.scope.toggle('repair')
  assert.equal(a.scope.isOpen('nearby'), false); assert.equal(a.scope.isOpen('repair'), true)
  assert.equal(a.remount().scope.isOpen('repair'), true, 'kept when BeamNG rebuilds the app')
  const b = app(storage)
  assert.equal(b.scope.isOpen('nearby'), false, 'kept after the game restarts'); assert.equal(b.scope.isOpen('repair'), true)
  b.scope.toggle('repair')
  assert.equal(b.scope.isOpen('repair', true), true, 'money owed keeps it open')
  saved['earthFreight.hudFolds'] = 'not json'
  assert.equal(app(storage).scope.isOpen('nearby'), true, 'bad storage falls back to the defaults')
  assert.equal(app().scope.isOpen('fuel'), false, 'and so does no storage')
  for (const id of ['nearby', 'dropoff', 'abandon', 'trailer', 'helitowns', 'heliboard']) {
    assert.ok(html.includes(`ng-click="toggle('${id}')"`), id + ' folds')
  }
  assert.ok(!html.includes("toggle('cargo')"), 'the Garage tab has no Cargo space section: job cards say what a job needs')
  assert.ok(html.includes("gToolOpen('repair', data.repairOwed > 0)"), 'a repair owed opens Repair')
  assert.ok(html.includes("gToolOpen('tow', data.tow.owed || data.tow.onFoot)"), 'a tow fee owed or being on foot opens Tow')
  for (const id of ['repair', 'tow', 'fuel', 'recover', 'licence']) assert.ok(html.includes(`ng-click="gTool('${id}')"`), id + ' opens from the service bay')
  // A drawer's header is followed by its contents, never by the rest of an old tag shown as text.
  for (const m of html.matchAll(/class="ef-drawer-x"[^>]*>&times;<\/button><\/div>([^<]*)/g)) assert.equal(m[1].trim(), '', 'no stray text after a drawer header')
})
test('one town job at a time opens to show its details and GPS', () => {
  const a = app()
  assert.equal(a.scope.jobOpen('bricks_gn1'), false)
  a.scope.toggleJob('bricks_gn1'); assert.equal(a.scope.jobOpen('bricks_gn1'), true)
  a.scope.toggleJob('parts_gn1'); assert.equal(a.scope.jobOpen('bricks_gn1'), false, 'opening another closes it')
  a.scope.toggleJob('parts_gn1'); assert.equal(a.scope.jobOpen('parts_gn1'), false, 'a second press closes it')
  assert.ok(townList.includes('ng-if="jobOpen(j.id)"'), 'a job opens on the Town tab')
  assert.ok(!townList.includes('takeJob(') && !townList.includes('type="range"'), 'but is taken on the jobs board, not in the list')
})
test('the dash shows money, the job and where you are', () => {
  const a = app()
  assert.equal(a.scope.trip({}), null, 'no job')
  const t = a.scope.trip({ load: { to: 'Servoz', distanceMetres: 4900, direction: 'west', pay: 4490 } })
  assert.deepEqual({ ...t }, { to: 'Servoz', metres: 4900, letters: 'W', pay: 4490, danger: false })
  const contract = { name: 'Grimsel Pass', started: false }
  assert.equal(a.scope.trip({ load: { contract, drop: { distanceMetres: 800 }, pay: 1 } }).to, 'Grimsel Pass start', 'a contract not started yet')
  assert.equal(a.scope.trip({ load: { contract, drop: { distanceMetres: 800 }, pay: 1 } }).metres, null, 'with no distance')
  const road = a.scope.trip({ load: { contract: { name: 'Grimsel Pass', started: true }, drop: { distanceMetres: 800 }, pay: 1 } })
  assert.equal(road.metres, 800, 'then the distance to the finish'); assert.equal(road.danger, true, 'in red')
  assert.equal(a.scope.distance(800), '800 m'); assert.equal(a.scope.distance(4900), '4.9 km'); assert.equal(a.scope.distance(null), '')
  assert.equal(a.scope.fuelStyle({ litres: 30, capacity: 60 }).width, '50%')
  assert.equal(a.scope.fuelStyle({ litres: 5, capacity: 60 }).background, '#eb5757', 'red when nearly empty')
  assert.equal(a.scope.flashBad({ flash: { kind: 'crash' } }), true); assert.equal(a.scope.flashBad({ flash: { kind: 'delivered' } }), false)
  const dash = html.slice(html.indexOf('class="ef-dash"'), html.indexOf('class="ef-corner"'))
  for (const part of ['data.balance', 'fuelStyle(data.fuel)', 'trip(data).to', 'data.where.title', 'data.where.area', 'data.where.street', 'DELIVER HERE', 'dashAlert(data)']) assert.ok(dash.includes(part), part)
})

test('the turning arrows: the dash and the cards under it point to the job, the pickup point, a beacon and a Mayday run', () => {
  const dash = html.slice(html.indexOf('class="ef-dash"'), html.indexOf('class="ef-corner"'))
  assert.ok(dash.includes('arrowStyle(dashArrow(data))'), 'the job, on the dash')
  assert.ok(dash.includes('arrowStyle(pickupStrip(data))'), 'the pickup point, on the dash')
  assert.ok(corner.includes('arrowStyle(data.beacon)'), 'a heli beacon, under the dash')
  assert.ok(corner.includes('arrowStyle(data.mayday)'), 'a Mayday run, under the dash')
  const a = app()
  assert.equal(a.scope.dashArrow({ load: { drop: { arrow: 35 }, contract: { name: 'Desert', started: false } } }), null, 'not before a contract starts')
  assert.equal(a.scope.dashArrow({ load: { drop: { arrow: 35 }, contract: { name: 'Desert', started: true } } }).arrow, 35, 'then to its finish')
  assert.equal(a.scope.dashArrow({ load: { to: 'Servoz', point: { near: false, arrow: 200 } } }).arrow, 200, 'a road job far out points to its drop-off too')
  assert.equal(a.scope.dashArrow({ load: { to: 'Servoz', point: { near: true, inZone: true, arrow: 200 } } }), null, 'but not once in the drop-off circle')
})

test('while on a job, the dash shows where to, how far and the pay, with a needle to the drop-off', () => {
  const dash = html.slice(html.indexOf('class="ef-dash"'), html.indexOf('class="ef-corner"'))
  const card = dash.slice(dash.indexOf('ng-if="!atDestination(data) && data.load'))
  assert.ok(card.indexOf('distance(trip(data).metres)') > 0, 'the distance left')
  assert.ok(card.includes('ng-if="trip(data).metres != null"'), 'hidden until there is a distance, such as before a dangerous contract starts')
  assert.ok(card.includes('data.load.pay') && card.includes('ng-style="arrowStyle(dashArrow(data))"'), 'the pay, and a needle')
  const a = app()
  assert.equal(a.scope.dashArrow({ load: { point: { near: true, arrow: 30 } } }).arrow, 30, 'to the drop-off point close by')
  assert.equal(a.scope.dashArrow({ load: { point: { near: false, arrow: 30 } } }).arrow, 30, 'and far out')
  assert.equal(a.scope.dashArrow({ load: { drop: { arrow: 10 } } }).arrow, 10, 'or to an off-road spot')
  assert.equal(a.scope.dashArrow({ load: { contract: { started: false }, drop: { arrow: 10 } } }), null, 'not before a contract starts')
  assert.equal(a.scope.dashArrow({ load: {} }), null, 'nothing to point at on the road')
})

test('the start page opens in a big window in the middle of the screen, with the HUD hidden until Back to the road', () => {
  const box = { style: { width: '380px', height: '620px' } }
  const startPage = { tag: 'div', parentNode: null }
  const element = [{ parentElement: box, querySelector: q => (q === '.ef-start' ? startPage : null) }]
  const a = app(undefined, element)
  assert.equal(startPage.parentNode, a.document.body, 'moved onto the page, out of the small app box')
  a.state({ state: 'READY', mode: 'resume', arrived: false, resume: {} })
  assert.equal(a.scope.intro.open, true)
  assert.deepEqual(box.style, { width: 'auto', height: 'auto' }, 'the app box stays small')
  a.scope.closeIntro()
  assert.equal(a.scope.intro.open, false)
  a.scope.openIntro(); a.remount()
  assert.equal(a.document.body.children.filter(c => c === startPage).length, 1, 'a rebuilt app puts back the one page')
  a.handlers.$destroy()
  assert.equal(startPage.parentNode, null, 'a removed app takes its page away')
  const page = html.slice(html.indexOf('class="ef-start"'), html.indexOf('class="ef-relocate"'))
  assert.ok(page.includes('position:fixed') && page.includes('z-index:2147483646'), 'over the game, under the parts bill and beacon boxes')
  assert.ok(source.includes('z-index:2147483647'), 'which sit one higher')
  for (const part of ['YOUR TRUCK', 'data.car.preview', 'data.car.name', 'data.car.value', 'data.car.repair', 'data.space.slots', 'data.trailer.owned.name',
    'YOUR CAREER', 'data.career.jobsDone', 'data.career.contractsDone', 'climbAt(data.car.climb)', 'RUST BUCKET', 'Welcome back', 'ng-model="intro.name"',
    'ng-click="newGame()"', 'openMap() : closeIntro()', 'earth_freight_starter.jpg']) assert.ok(page.includes(part), part)
})
test('loading straight back at the save, as online does, still opens the start page once', () => {
  const a = app()
  a.state({ state: 'READY', mode: 'resume', arrived: true, resume: {} })
  assert.equal(a.scope.intro.open, true, 'the start page opens, so the title music plays')
  a.scope.closeIntro()
  a.state({ state: 'READY', mode: 'resume', arrived: true, resume: {} })
  assert.equal(a.scope.intro.open, false, 'only once each load')
  a.remount(); a.state({ state: 'READY', mode: 'resume', arrived: true, resume: {} })
  assert.equal(a.scope.intro.open, false, 'not again when a menu rebuilds the HUD')
  const b = app()
  b.state({ state: 'READY', mode: 'resume', arrived: true, resume: {}, stranded: true })
  assert.equal(b.scope.intro.open, false, 'not over something that needs the HUD')
})
test('online, the name box starts with the name the player joined the server with, until they type their own', () => {
  const a = app()
  a.state({ state: 'READY', mode: 'resume', arrived: true, resume: {}, onlineName: 'Knight<08>KR' })
  assert.equal(a.scope.intro.name, 'Knight08KR', 'filled in, tidied like a typed name')
  a.scope.closeIntro()
  assert.ok(a.commands.some(c => c.includes('setPlayerName("Knight08KR")')), 'and kept when the page closes')
  const b = app()
  b.state({ state: 'READY', mode: 'resume', arrived: true, resume: {}, playerName: 'Merick', onlineName: 'Other' })
  assert.equal(b.scope.intro.name, 'Merick', 'a name they typed comes first')
})
test('a hitched trailer with no cargo boxes says so, with Fit cargo boxes taking the player to its parts', () => {
  const a = app()
  const trailer = space => ({ owned: { name: 'Dry Van', out: true, hitched: true, space } })
  a.state({ state: 'READY', mode: 'free', trailer: trailer({ slots: 0, kg: 0 }) })
  assert.equal(a.scope.trailerEmpty(a.scope.data), true, 'no room yet')
  assert.equal(a.scope.trailerEmpty({ trailer: trailer({ slots: 4, kg: 2000 }) }), false, 'boxes fitted')
  assert.equal(a.scope.trailerEmpty({ trailer: trailer({ slots: 0, litres: 30000 }) }), false, 'a tanker has room')
  assert.equal(a.scope.trailerEmpty({ trailer: { owned: { out: true, hitched: false, space: { slots: 0 } } } }), false, 'only once hitched')
  a.scope.openTrailerParts()
  assert.match(a.commands.at(-1), /trailerPartsMenu\(\)/)
  assert.equal(html.split('ng-click="openTrailerParts()"').length - 1, 2, 'on the jobs board and the Garage tab')
})
test('each job on the board says which way it goes and, for a business, its town', () => {
  assert.equal(html.split('{{j.compass}}').length - 1, 2, 'on the jobs board and the Town page')
  assert.equal(html.split("{{j.town.near ? 'near ' : ''}}{{j.town.name}}").length - 1, 2)
})
test('on a new game the page sends the player to the map, with Start here under the dash', () => {
  const a = app()
  a.state({ state: 'READY', mode: 'free' })
  a.state({ state: 'READY', mode: 'start', arrived: false, startHereAllowed: true })
  assert.equal(a.scope.intro.open, true)
  a.scope.openMap()
  assert.equal(a.scope.intro.open, false, 'Choose my start on the map closes the page')
  assert.ok(corner.includes('ng-click="startHere()"'), 'Start here is under the dash')
  assert.match(a.commands.at(-1), /freeroam_bigMapMode\.enterBigMap/, 'and opens the map, which on Earth is Earth\'s own')
  assert.ok(html.includes('ng-click="firstLaunch(data) ? openMap() : closeIntro()"'), 'from the big button on a new game')
  const b = app()
  b.state({ state: 'READY', mode: 'free' }); b.scope.openIntro(); b.scope.closeIntro()
  assert.equal(b.scope.desk.open, false, 'Back to the road leaves the desk closed')
})
test('teleporting from the start page closes it, and a bill, insurance or being stranded closes it too', () => {
  const a = app()
  a.state({ state: 'READY', mode: 'resume', arrived: false, resume: {} })
  a.scope.teleportToResume()
  assert.equal(a.scope.intro.open, true, 'nothing happens while Lua does not allow it')
  a.state({ state: 'READY', mode: 'resume', arrived: false, resume: {}, teleportAllowed: true })
  a.scope.teleportToResume()
  assert.equal(a.commands.at(-1), fixed('teleportToResume()')); assert.equal(a.scope.intro.open, false, 'closed so the world can be seen loading')
  for (const extra of [{ partsChange: {} }, { carChange: {} }, { insurance: {} }, { stranded: {} }]) {
    a.state({ state: 'READY', mode: 'free', arrived: true }); a.scope.openIntro()
    a.state({ state: 'READY', mode: 'free', arrived: true, ...extra })
    assert.equal(a.scope.intro.open, false, Object.keys(extra)[0] + ' closes the page')
  }
  a.scope.openIntro(); a.state({ state: 'READY', mode: 'free', arrived: true, stranded: {} })
  assert.equal(a.scope.intro.open, true, 'opened again by the player, it stays open')
})
test('the Rust Bucket to Rig marker sits by the car value', () => {
  const a = app()
  assert.equal(a.scope.climbAt(0), '0%'); assert.equal(a.scope.climbAt(0.5), '50%'); assert.equal(a.scope.climbAt(3), '100%'); assert.equal(a.scope.climbAt('x'), '0%')
  assert.equal(a.scope.climbLabel(0), 'Still a rust bucket.'); assert.equal(a.scope.climbLabel(0.42), '42% of the way to a rig'); assert.equal(a.scope.climbLabel(1), 'You drive a rig.')
})

test('sightseeing: Go sightseeing sits under Street View, and sightseeing swaps the job card and tabs for Return to your job', () => {
  const street = html.indexOf('ng-click="openStreetView()"')
  const go = html.indexOf('ng-click="goSightseeing()"')
  assert.ok(street > 0 && go > street, 'Go sightseeing comes after the Street View button')
  const panel = corner.slice(corner.indexOf('<div ng-if="data.sightseeing.on && !data.admin.drive"'))
  assert.ok(panel.includes('ng-click="returnToJob()"'), 'Return to your job in the sightseeing card under the dash')
  assert.ok(desk.includes('class="ef-panel" role="tabpanel" ng-if="!data.sightseeing.on"'), 'the desk pages hidden while sightseeing')
  assert.ok(html.includes('ng-if="!atDestination(data) && data.load && !data.sightseeing.on"'), 'and the job on the dash')
  assert.ok(source.includes("core('goSightseeing()')") && source.includes("core('returnToJob()')"), 'both buttons call the game')
})

test('Street View: the address sits in a box with a Copy button, which only copies the local address', () => {
  assert.ok(html.includes('ng-click="copyStreetView()"'), 'Copy button for the address')
  const a = readyApp()
  const before = a.commands.length
  a.scope.copyStreetView(); assert.equal(a.commands.length, before, 'nothing to copy before a state arrives')
  a.state({ state: 'READY', streetView: { on: true, url: 'http://evil.example/");os.exit()--' } }); a.scope.copyStreetView()
  assert.equal(a.commands.length, before, 'only a local address is ever copied')
  a.state({ state: 'READY', streetView: { on: true, url: 'http://127.0.0.1:47170/' } }); a.scope.copyStreetView()
  assert.equal(a.commands.at(-1), 'setClipboard("http://127.0.0.1:47170/")')
})

test('every local page Copy button copies the browser window address the game really hands out', () => {
  const a = readyApp()
  const pages = [
    ['copyStreetView', { streetView: { on: true, url: 'http://127.0.0.1:47170/window/street-view' } }, 'http://127.0.0.1:47170/window/street-view'],
    ['copyBaseMap', { baseMap: { on: true, url: 'http://127.0.0.1:47170/window/base-map' } }, 'http://127.0.0.1:47170/window/base-map'],
    ['copyRadio', { radio: { on: true, url: 'http://127.0.0.1:47170/window/radio' } }, 'http://127.0.0.1:47170/window/radio'],
    ['copyNavigation', { navigation: { url: 'http://127.0.0.1:47170/window/stickman_gps' } }, 'http://127.0.0.1:47170/window/stickman_gps'],
    ['copyTrackMaker', { trials: { builder: { mapUrl: 'http://127.0.0.1:47170/window/track-maker' } } }, 'http://127.0.0.1:47170/window/track-maker'],
  ]
  for (const [fn, state, url] of pages) {
    a.state(Object.assign({ state: 'READY' }, state))
    const before = a.commands.length
    a.scope[fn]()
    assert.equal(a.commands.length, before + 1, fn + ' copies')
    assert.equal(a.commands.at(-1), 'setClipboard("' + url + '")', fn)
  }
  // Another tab's address, or one that is not on this computer, is never copied.
  const before = a.commands.length
  a.state({ state: 'READY', radio: { on: true, url: 'http://127.0.0.1:47170/window/base-map' } }); a.scope.copyRadio()
  a.state({ state: 'READY', radio: { on: true, url: 'http://evil.example:47170/window/radio' } }); a.scope.copyRadio()
  a.state({ state: 'READY', radio: { on: true, url: 'http://127.0.0.1:47170/window/radio");os.exit()--' } }); a.scope.copyRadio()
  assert.equal(a.commands.length, before)
})

test('real businesses: the HUD picks one that suits the load, moves it to the road and tells the game', async () => {
  const asked = []
  const shops = [
    { type: 'node', id: 5, lat: -33.80, lon: 150.80, tags: { name: 'Corner Cafe', amenity: 'cafe' } },
    { type: 'node', id: 9, lat: -33.80, lon: 150.80, tags: { name: "O'Brien \"Tools\"", shop: 'hardware' } },
    { type: 'way', id: 3, center: { lat: -33.801, lon: 150.801 }, tags: { name: 'Brick & Co', shop: 'trade' } }
  ]
  const road = [{ geometry: [{ lat: -33.8003, lon: 150.800 }, { lat: -33.8003, lon: 150.802 }] }]
  const fetch = (url, opts) => {
    asked.push(decodeURIComponent(opts.body.slice(5)))
    const roads = asked.at(-1).includes('highway')
    return Promise.resolve({ ok: true, json: () => Promise.resolve({ elements: roads ? road : shops }) })
  }
  const a = app(null, null, { fetch, Promise })
  const lookup = { key: 'gn42:bricks', town: 'St Clair', latitude: -33.8, longitude: 150.8, good: 'bricks', metres: 1500, widerMetres: 3000 }
  // Bricks go to a builders' merchant before a hardware store; a cafe never.
  const list = a.scope.businessCandidates(shops, lookup.key, 'bricks')
  assert.deepEqual([...list.map(b => b.kind)], ['builders', 'hardware'])
  assert.equal(a.scope.businessCandidates(shops, 'gn42:fuel', 'fuel').length, 0, 'nothing for fuel here')
  a.state({ state: 'READY', load: { to: 'St Clair', lookup } })
  a.state({ state: 'READY', load: { to: 'St Clair', lookup } })
  await new Promise(r => setImmediate(r)); await new Promise(r => setImmediate(r))
  await new Promise(r => setTimeout(r, 10))
  assert.equal(asked.length, 2, 'one search and one road lookup, asked once even with two updates')
  assert.ok(asked[0].includes('around:1500,-33.800000,150.800000'), 'around the town')
  const sent = a.commands.at(-1)
  assert.match(sent, /^if earthFreight_core then earthFreight_core\.setBusiness\("gn42:bricks","Brick%20%26%20Co","builders",-33\.8003\d*,150\.801\d*\) end$/)
  // A name with quotes cannot break out of the command.
  const b = app(null, null, { fetch: (u, o) => Promise.resolve({ ok: true, json: () => Promise.resolve({ elements: o.body.includes('highway') ? road : [shops[1]] }) }), Promise })
  b.scope.lookUpBusiness({ ...lookup, key: 'gn43:bricks' })
  await new Promise(r => setTimeout(r, 10))
  assert.ok(b.commands.at(-1).includes('"O\'Brien%20%22Tools%22"'), 'quotes encoded')
  // Nothing anywhere: the game is told, after one wider search.
  const none = []
  const c = app(null, null, { fetch: (u, o) => { none.push(o.body); return Promise.resolve({ ok: true, json: () => Promise.resolve({ elements: [] }) }) }, Promise })
  c.scope.lookUpBusiness({ ...lookup, key: 'gn44:water' })
  await new Promise(r => setTimeout(r, 10))
  assert.equal(none.length, 2, 'searched wider once'); assert.ok(decodeURIComponent(none[1]).includes('around:3000'))
  assert.equal(c.commands.at(-1), fixed('noBusiness("gn44:water")'))
  // No web: nothing is sent, and the usual drop-off stays.
  const d = app(null, null, { fetch: () => Promise.reject(new Error('offline')), Promise })
  const before = d.commands.length
  d.scope.lookUpBusiness({ ...lookup, key: 'gn45:parts' })
  await new Promise(r => setTimeout(r, 10))
  assert.equal(d.commands.length, before, 'nothing sent when offline')
  assert.equal(d.scope.lookUpBusiness({ ...lookup, key: 'bad key"' }), null, 'odd keys ignored')
})

test('real businesses: the job card names the business, counts down the last metres and delivers there', () => {
  assert.ok(html.includes('{{distance(data.load.business.distanceMetres)}} to {{data.load.business.name}}'), 'countdown')
  const a = app()
  a.state({ state: 'READY', load: { to: 'St Clair', pay: 900, distanceMetres: 5000, business: { name: 'Bunnings', near: true, distanceMetres: 120, inZone: false, delivery: { allowed: false } } } })
  assert.equal(a.scope.trip(a.scope.data).to, 'Bunnings, St Clair')
  assert.equal(a.scope.trip(a.scope.data).metres, 120, 'exact metres when close'); assert.equal(a.scope.atShop(a.scope.data), true)
  const before = a.commands.length
  a.scope.deliverJob(); assert.equal(a.commands.length, before, 'not delivered outside the circle')
  a.state({ state: 'READY', load: { to: 'St Clair', pay: 900, business: { name: 'Bunnings', near: true, distanceMetres: 12, inZone: true, delivery: { allowed: true } } } })
  a.scope.deliverJob(); assert.equal(a.commands.at(-1), fixed('deliverJob()'))
})

test('Street View has its own tab with sightseeing, and the header only shows a marker while it is on', () => {
  const a = app()
  assert.equal(a.scope.tabs.find(tab => tab.id === 'streetview').label, 'Street View')
  const panel = html.slice(html.indexOf(`ng-if="tab === 'streetview'"`), html.indexOf(`ng-if="tab === 'radio'"`))
  for (const part of ['openStreetView()', 'stopStreetView()', 'copyStreetView()', 'goSightseeing()', 'Turn on', 'Turn off', 'Open again'])
    assert.ok(panel.includes(part), part + ' on the Street View tab')
  const header = desk.slice(0, desk.indexOf('class="ef-panel"'))
  for (const part of ['openStreetView()', 'copyStreetView()', 'goSightseeing()']) assert.ok(!header.includes(part), part + ' not in the header')
  assert.ok(header.includes(`ng-if="data.streetView.on && !data.sightseeing.on"`) && header.includes(`setTab('streetview')`), 'marker opens the tab')
  // The desk's pages are hidden while sightseeing, so its card keeps Street View to hand.
  const seeing = corner.slice(corner.indexOf('<div ng-if="data.sightseeing.on && !data.admin.drive"'))
  assert.ok(seeing.includes('openStreetView()') && seeing.includes('copyStreetView()'), 'Street View while sightseeing')
  a.scope.setTab('streetview'); assert.equal(a.scope.tab, 'streetview')
})

test('the desk has its pages down its side, each with its tabs along the top, and Time Trials, Land Race, Mayday Rescue, Street View and Radio have their own', () => {
  const a = app()
  const pg = id => a.scope.pages.find(p => p.id === id)
  assert.deepEqual(JSON.parse(JSON.stringify(a.scope.pages.map(p => [p.label, p.tabs]))), [['Jobs', ['town', 'route']], ['Garage', ['garage']], ['Insurance', ['insurance']],
    ['Relocate', ['relocate', 'heli', 'plane']], ['Base', ['home']], ['World Tour', ['tour']], ['Mayday Rescue', ['mayday']], ['Time Trials', ['trials']], ['Land Race', ['race']],
    ['Street View', ['streetview']], ['Radio', ['radio']], ['Stickman GPS', ['stickman_gps']]])
  assert.deepEqual([...a.scope.mainPages.map(p => p.label)], ['Jobs', 'Garage', 'Insurance', 'Relocate', 'Base', 'World Tour', 'Mayday Rescue'], 'the main pages, big')
  assert.deepEqual([...a.scope.minorPages.map(p => p.label)], ['Time Trials', 'Land Race', 'Street View', 'Radio', 'Stickman GPS'], 'the extras, in the smaller More list')
  assert.equal(a.scope.tabs.at(-2).label, 'Land Race')
  assert.equal(a.scope.tabs.at(-1).label, 'Time Trials')
  assert.ok(desk.includes('ng-repeat="p in mainPages"') && desk.includes('ng-repeat="p in minorPages"') && desk.includes('ng-repeat="t in pageTabs(pageOf(tab))"'))
  assert.ok(desk.includes("pageOf(tab) !== 'jobs'"), 'the Jobs page has no Town and Route buttons: it shows both')
  a.state({ state: 'READY', arrived: true })
  assert.deepEqual([...a.scope.pageTabs('jobs').map(t => t.id)], ['route'], 'out of town: no Town tab')
  a.state({ state: 'READY', arrived: true, town: { jobs: [] } })
  assert.deepEqual([...a.scope.pageTabs('jobs').map(t => t.id)], ['town', 'route'], 'in a town: Town first')
  a.scope.setPage(pg('travel')); assert.equal(a.scope.tab, 'relocate', 'a page opens on its first tab')
  a.scope.setTab('heli'); a.scope.setPage(pg('garage')); a.scope.setPage(pg('travel'))
  assert.equal(a.scope.tab, 'heli', 'or the one the player last had there')
  a.scope.setPage(pg('trials')); assert.equal(a.scope.tab, 'trials', 'Time Trials is its own page')
  a.scope.setPage(pg('race')); assert.equal(a.scope.tab, 'race', 'and so is Land Race')
  assert.equal(a.scope.pageShown(pg('mayday')), false, 'no Mayday call: no Mayday Rescue page')
  a.state({ state: 'READY', arrived: true, town: { jobs: [] }, mayday: { open: true, round: 3 } })
  assert.equal(a.scope.pageShown(pg('mayday')), true, 'a call out: the Mayday Rescue page shows')
  assert.equal(a.scope.pageAlert(pg('mayday')), true, 'marked until the player looks')
  a.scope.setPage(pg('mayday')); assert.equal(a.scope.tab, 'mayday')
  a.scope.setPage(pg('streetview')); assert.equal(a.scope.tab, 'streetview', 'Street View is its own page')
  a.scope.setPage(pg('radio')); assert.equal(a.scope.tab, 'radio', 'and so is Radio')
  a.state({ state: 'READY', arrived: true, town: { jobs: [] } })
  assert.equal(a.scope.pageOf('heli'), 'travel')
  assert.equal(a.scope.pageAlert(pg('jobs')), false, 'no jobs: no mark')
  a.state({ state: 'READY', arrived: true, town: { jobs: [{ allowed: true }] } })
  assert.equal(a.scope.pageAlert(pg('jobs')), true, 'a page is marked when one of its tabs is')
  assert.equal(a.scope.helpFor('garage'), 'car')
})
test('Mayday Rescue: its tab shows only while a call is out, and the edge buttons send fixed commands', () => {
  const a = app()
  assert.ok(source.includes('scope.tabShown(id)'), 'tabs can hide')
  a.state({ state: 'READY', arrived: true })
  assert.equal(a.scope.tabShown('mayday'), false, 'no call: no tab')
  assert.equal(a.scope.tabShown('route'), true, 'the others always show')
  const edges = [{ id: 'n', name: 'North', allowed: true }, { id: 'e', name: 'East', allowed: false },
    { id: 'x"); evil("', name: 'Bad', allowed: true }]
  const call = { round: 4, open: true, name: 'Gobi Desert', reward: 80000, edges, secondsLeft: 3600 }
  a.state({ state: 'READY', arrived: true, mayday: call })
  assert.equal(a.scope.tabShown('mayday'), true, 'a call: the tab shows')
  assert.equal(a.scope.tabAlert('mayday'), true, 'and is marked until the player looks')
  a.scope.openDesk('mayday')
  assert.equal(a.scope.tabAlert('mayday'), false, 'looked at')
  a.state({ state: 'READY', arrived: true, mayday: { ...call, round: 5 } })
  assert.equal(a.scope.tabAlert('mayday'), false, 'a new call while reading the tab is seen')
  assert.equal(a.scope.desk.open, true, 'and the desk stays open')
  a.scope.setTab('route')
  a.state({ state: 'READY', arrived: true, mayday: { ...call, round: 6 } })
  assert.equal(a.scope.tabAlert('mayday'), true, 'a new call elsewhere is marked')
  a.commands.length = 0
  for (const e of edges) a.scope.maydayEdge(e)
  a.scope.maydayEdge(null)
  assert.deepEqual(a.commands, [fixed('maydayEdge("n")')], 'only an allowed edge, by its letter')
  const panel = html.slice(html.indexOf(`ng-if="tab === 'mayday' && data.mayday"`), html.indexOf(`ng-if="tab === 'race'"`))
  for (const part of ['MAYDAY RESCUE', 'maydayEdge(e)', 'data.mayday.running', 'data.mayday.winner', 'copyCoordinates(data.mayday.scene)',
    'nobody can relocate inside the circle'])
    assert.ok(panel.includes(part), part)
  // Landing on an edge opens the tab, and the tab goes when the call does.
  a.state({ state: 'READY', arrived: true, mayday: { ...call, round: 6, running: { edge: 'North', seconds: 5 } } })
  assert.equal(a.scope.tab, 'mayday', 'a run opens the tab')
  a.state({ state: 'READY', arrived: true })
  assert.equal(a.scope.tab, 'route', 'no call: back to Route')
  for (const gone of ['shipDay', 'goToPort', 'takeContainer']) assert.ok(!html.includes(gone) && !source.includes(gone), gone + ' is gone')
  // The off-road drop's arrow points to the scene, on this tab and on the Route tab while on a run.
  assert.ok(panel.includes('arrowStyle(data.mayday)'), 'an arrow on the tab')
  assert.ok(corner.includes('ng-if="data.mayday.running"') && corner.includes('arrowStyle(data.mayday)'), 'and under the dash')
  assert.equal(a.scope.arrowStyle({ arrow: 90 }).transform, 'rotate(90deg)')
})
test('Mayday Rescue card: shows under the dash for a new call, plays the alert once, and stays closed after a restart', () => {
  const saved = {}
  const storage = { getItem: k => saved[k] ?? null, setItem: (k, v) => { saved[k] = String(v) } }
  const played = []
  class Audio { constructor(src) { this.src = src } play() { played.push(this); return { catch() {} } } }
  let a = app(storage, undefined, { Audio })
  const call = { round: 7, open: true, name: 'Coober Pedy', region: 'South Australia', story: 'A road train lost a wheel.',
    reward: 80000, edges: [], secondsLeft: 7000, distanceMetres: 1284000, racers: 2 }
  a.state({ state: 'READY', arrived: true })
  assert.equal(a.scope.maydayCard(), false, 'no call: no card')
  a.state({ state: 'READY', arrived: true, mayday: call })
  assert.equal(a.scope.desk.open, false, 'the desk stays closed')
  assert.equal(a.scope.maydayCard(), true, 'a new call: the card shows')
  assert.equal(a.scope.hudAlert(), 'mayday', 'and the strip gets a red dot')
  assert.equal(played.length, 1, 'the alert plays')
  assert.equal(played[0].src, '/ui/modules/apps/TruckingCareerDC/mayday_alert.wav')
  a.state({ state: 'READY', arrived: true, mayday: { ...call, secondsLeft: 6990 } })
  assert.equal(played.length, 1, 'only once for a call')
  // Closed with Not now: gone, with its dot, and not back after the game restarts.
  a.scope.closeMaydayCard()
  assert.equal(a.scope.maydayCard(), false, 'closed')
  assert.equal(a.scope.tabAlert('mayday'), false, 'counts as seen')
  assert.equal(saved['earthFreight.maydaySeen'], '7')
  a = app(storage, undefined, { Audio })
  a.state({ state: 'READY', arrived: true, mayday: call })
  assert.equal(a.scope.maydayCard(), false, 'not back after a restart')
  assert.equal(played.length, 1, 'and no sound')
  // The next call gets a new card. Open Mayday Rescue opens the HUD on the tab.
  a.state({ state: 'READY', arrived: true, mayday: { ...call, round: 8 } })
  assert.equal(a.scope.maydayCard(), true, 'the next call: a new card')
  assert.equal(played.length, 2)
  a.scope.openMaydayCard()
  assert.equal(a.scope.desk.open, true, 'Open Mayday Rescue opens the desk')
  assert.equal(a.scope.tab, 'mayday', 'on the Mayday Rescue tab')
  assert.equal(a.scope.maydayCard(), false, 'and the card goes')
})
test('Time Trials start sounds: a beep for each start light, then lights out at GO', () => {
  const played = [], made = []
  class Audio { constructor(src) { this.src = src; made.push(this) } load() {} play() { played.push(this.src.split('/').pop()); return { catch() {} } } }
  const a = app(undefined, undefined, { Audio })
  assert.ok(made.some(x => x.src.endsWith('/lights_beep.wav')) && made.some(x => x.src.endsWith('/lights_out.wav')), 'loaded as the HUD starts')
  const at = run => a.state({ state: 'READY', arrived: true, trials: { inCar: true, tracks: [], run: { total: 5, next: 1, ...run } } })
  at({ state: 'approach' }); at({ state: 'staged' })
  assert.equal(played.length, 0, 'nothing before the first light')
  at({ state: 'staged', countdown: 3 }); at({ state: 'staged', countdown: 3 }); at({ state: 'staged', countdown: 2 }); at({ state: 'staged', countdown: 1 })
  assert.deepEqual([...played], ['lights_beep.wav', 'lights_beep.wav', 'lights_beep.wav'], 'one beep for each light')
  at({ state: 'running' }); at({ state: 'running', time: 1 })
  assert.deepEqual(played.slice(3), ['lights_out.wav'], 'and lights out once, at GO')
  at({ state: 'staged', countdown: 3 }); at({ state: 'cancelled' }); at({ state: 'approach' })
  assert.equal(played.length, 5, 'a stopped countdown plays no GO')
  at({ state: 'running' }); at({ state: 'finished', result: { time: 60 } })
  assert.equal(played.length, 5, 'nothing for a run that sets no time')
  at({ state: 'running' }); at({ state: 'finished', result: { time: 60, first: true } })
  assert.deepEqual(played.slice(5), ['new_best.wav'], 'the first time on a track: the cheer')
  at({ state: 'running' }); at({ state: 'finished', result: { time: 59, best: true, delta: -1 } })
  assert.deepEqual(played.slice(6), ['new_best.wav'], 'a new best: the cheer')
  at({ state: 'running' }); at({ state: 'finished', result: { time: 62, delta: 2.5 } }); at({ state: 'finished', result: { time: 62, delta: 2.5 } })
  assert.deepEqual(played.slice(7), ['slower.wav'], 'slower than the best: the funny one, once')
  const beeps = made.filter(x => x.src.endsWith('/lights_beep.wav')).length
  assert.ok(beeps >= 4, 'a new player for each beep, as the Mayday alert plays: ' + beeps)
})
test('a sound the game will not play is written to the game\'s log, with why', async () => {
  class Audio { constructor(src) { this.src = src } load() {} play() { return Promise.reject(Object.assign(new Error('x'), { name: 'NotAllowedError' })) } }
  const a = app(undefined, undefined, { Audio })
  const at = run => a.state({ state: 'READY', arrived: true, trials: { inCar: true, tracks: [], run: { total: 5, next: 1, ...run } } })
  at({ state: 'staged', countdown: 3 })
  for (let i = 0; i < 3; i++) await new Promise(r => setImmediate(r))
  const logged = a.commands.map(String).filter(c => c.includes('did not play'))
  assert.equal(logged.length, 1, 'logged once')
  assert.ok(logged[0].includes("log('W', 'earthFreight', 'HUD sound lights_beep.wav did not play: NotAllowedError')"), logged[0])
})
test('the desk and the help close by themselves for the pit prep screen and the start lights', () => {
  const a = app()
  const at = run => a.state({ state: 'READY', arrived: true, trials: { inCar: true, tracks: [], run: { total: 5, next: 1, ...run } } })
  at({ state: 'approach', stage: 'going' })
  a.scope.openDesk('trials'); a.scope.help('trials')
  at({ state: 'approach', stage: 'ready', pickTyres: true })
  assert.equal(a.scope.desk.open, false, 'the pit prep screen: the desk closes'); assert.equal(a.scope.helpOpen(), false, 'and the help')
  a.scope.openDesk('trials'); a.scope.help('trials')
  at({ state: 'approach', stage: 'ready' })
  assert.equal(a.scope.desk.open, true, 'opened again after picking tyres, it stays open')
  at({ state: 'staged' })
  assert.equal(a.scope.desk.open, false, 'closed as the lights begin'); assert.equal(a.scope.helpOpen(), false, 'and the help too')
  a.scope.openDesk('trials'); at({ state: 'staged', countdown: 2 })
  assert.equal(a.scope.desk.open, true, 'opened again during the lights, it stays open')
})
test('the pit prep screen: the track, the tyres and a Tune button for the game\'s tuning menu', () => {
  const a = app()
  const track = { id: 'turini', name: 'Turini', km: 12.3, best: 400.5 }
  const car = { owned: true, tyres: 'road', tyresAllowed: true, tyreChoices: [{ id: 'road', name: 'Road', about: 'a' }, { id: 'rally', name: 'Rally', about: 'b' }] }
  a.state({ state: 'READY', arrived: true, trials: { inCar: true, car, tracks: [track, { id: 'x' }], run: { id: 'turini', total: 9, state: 'approach', stage: 'ready', pickTyres: true } } })
  assert.equal(a.scope.raceStartTrack(), a.scope.data.trials.tracks[0], 'its row on the tab')
  const overlay = html.indexOf('raceFx.show" aria-hidden="true"')
  const pits = html.slice(html.indexOf('ef-pits'), overlay)
  for (const bit of ['PIT PREP', 'tuneRaceCar()', 'setRaceTyres(t)', 'PICK YOUR TYRES', 'raceStartTrack().best', 'raceStartTrack().board | limitTo:5', 'ng-src="{{data.trials.car.picture}}"']) assert.ok(pits.includes(bit), bit)
  assert.ok(html.indexOf('ef-pits') > 0 && html.indexOf('ef-pits') < overlay, 'outside the click-through race overlay')
  a.scope.tuneRaceCar()
  assert.ok(a.commands.some(c => String(c).includes('menu.vehicleconfig.tuning')), 'Tune opens the game\'s tuning menu')
  a.state({ state: 'READY', arrived: true, trials: { inCar: true, car, tracks: [track], run: { id: 'turini', total: 9, state: 'running', stage: 'ready' } } })
  const n = a.commands.length; a.scope.tuneRaceCar(); assert.equal(a.commands.length, n, 'not during a run')
})
test('Tune the car: a panel over the tuning screen reminds to press Apply, and Back to grid closes the menu', () => {
  const a = app()
  const car = { owned: true, tyres: 'road', tyresAllowed: true, tyreChoices: [] }
  a.state({ state: 'READY', arrived: true, trials: { inCar: true, car, tracks: [], run: { id: 'turini', total: 9, state: 'approach', stage: 'ready', pickTyres: true } } })
  const panels = () => a.document.body.children.filter(c => c.attributes['aria-label'] === 'Tuning the race car')
  const words = el => [el.textContent, ...el.children.map(words)].join(' ')
  a.scope.tuneRaceCar()
  assert.ok(a.commands.includes(fixed('tuneRaceCarOpening()')), 'Lua is told the tuning screen is the race car\'s')
  assert.equal(panels().length, 1, 'the panel shows')
  assert.equal(panels()[0].style.cssText.includes('top:25%'), true, 'about three quarters of the way up the screen')
  assert.match(words(panels()[0]), /Press Apply/)
  const back = panels()[0].children.find(c => c.tag === 'button')
  assert.equal(back.textContent, 'Back to grid')
  back.onclick()
  assert.equal(panels().length, 0, 'Back to grid closes it')
  assert.match(a.commands.at(-1), /ChangeState', \{state = 'play'\}/, 'and the tuning screen, back to driving')
  a.scope.tuneRaceCar(); a.root.EarthFreightTunePanel({}, { open: false })
  assert.equal(panels().length, 0, 'Lua closes it when the tuning screen closes another way (Escape)')
  a.scope.tuneRaceCar(); a.remount()
  assert.equal(panels().length, 0, 'and the HUD built again closes it')
})
test('pit prep: Go to the line closes it, Pit prep opens it again, and Run again is the big button after a run', () => {
  const a = app()
  const at = run => a.state({ state: 'READY', arrived: true, trials: { inCar: true, tracks: [], run: { id: 'turini', track: 'Turini', total: 9, stage: 'ready', ...run } } })
  const pits = html.slice(html.indexOf('ef-pits'), html.indexOf('raceFx.show" aria-hidden="true"'))
  assert.ok(pits.includes('ng-click="trialPits(false)"') && pits.includes('GO TO THE LINE'), 'Go to the line on pit prep')
  at({ state: 'approach', pickTyres: true })
  a.scope.trialPits(false); assert.equal(a.commands.at(-1), fixed('trialPits(false)'))
  at({ state: 'approach', pitsAllowed: true })
  a.scope.trialPits(true); assert.equal(a.commands.at(-1), fixed('trialPits(true)'))
  assert.ok(html.includes('ng-if="data.trials.run.pitsAllowed" ng-click="trialPits(true)"'), 'Pit prep on the run card')
  assert.equal(a.scope.bigAction(), null, 'no big button at the bottom for Start')
  const banner = html.slice(html.indexOf('ON THE LINE: PRESS START') - 900, html.indexOf('ON THE LINE: PRESS START') + 1200)
  assert.ok(banner.includes('ng-click="trialStart()"') && banner.includes('>START</button>'), 'Start sits just under the ON THE LINE banner')
  assert.ok(html.indexOf('ON THE LINE: PRESS START') < html.indexOf('raceFx.show" aria-hidden="true"'), 'outside the hidden-from-screen-readers race overlay')
  at({ state: 'running', againAllowed: true, stopAllowed: true })
  const n = a.commands.length; a.scope.trialPits(true); assert.equal(a.commands.length, n, 'not during a run')
  assert.equal(a.scope.bigAction(), null, 'no big button during a run')
  at({ state: 'finished', againAllowed: true })
  assert.equal(a.scope.bigAction().label, 'Run again', 'Run again after the finish')
  a.scope.runBigAction(); assert.equal(a.commands.at(-1), fixed('trialAgain()'))
  at({ state: 'finished', againAllowed: false })
  assert.equal(a.scope.bigAction(), null, 'none while it can\'t')
})
test('EMP sound: plays once for each EMP the game counts, never for the count a fresh HUD first sees', () => {
  const played = [], made = []
  class Audio { constructor(src) { this.src = src; this.loaded = 0; made.push(this) } load() { this.loaded++ } play() { played.push(this); return { catch() {} } } }
  const a = app(undefined, undefined, { Audio })
  assert.equal(made.filter(x => x.src.endsWith('/emp.wav')).length, 1, 'the EMP sound is loaded as the HUD starts')
  a.state({ state: 'READY', arrived: true, empSound: 3 })
  assert.equal(played.length, 0, 'the first count is old news')
  a.state({ state: 'READY', arrived: true, empSound: 3 })
  assert.equal(played.length, 0, 'no change: no sound')
  a.state({ state: 'READY', arrived: true, empSound: 4 })
  assert.equal(played.length, 1, 'one more EMP: the sound plays')
  assert.equal(played[0].src, '/ui/modules/apps/TruckingCareerDC/emp.wav')
  assert.equal(made.filter(x => x.src.endsWith('emp.wav')).length, 1, 'loaded once, as the HUD starts')
  assert.ok(made.every(x => x.loaded === 1), 'every sound fetched ahead, so the first one plays')
  a.state({ state: 'DRIVING', arrived: false, empSound: 5 })
  assert.equal(played.length, 2, 'and again while driving')
  assert.equal(a.scope.empBangs(), 2)
  const quiet = app()
  quiet.state({ state: 'READY', arrived: true, empSound: 0 })
  quiet.state({ state: 'READY', arrived: true, empSound: 1 })
  assert.equal(quiet.scope.empBangs(), 1, 'without Audio it still counts, silently')
})
test('Title music: loops at 80% while the start page is open, fades out over six seconds when it closes, and Music: Off turns it off for good', () => {
  const made = []
  class Audio {
    constructor(src) { this.src = src; this.paused = true; this.plays = 0; made.push(this) }
    load() {} play() { this.paused = false; this.plays++; return { catch() {} } } pause() { this.paused = true }
  }
  const storage = { getItem(k) { return this[k] }, setItem(k, v) { this[k] = v } }
  const a = app(storage, undefined, { Audio })
  const music = () => made.filter(x => x.src.endsWith('/title_music.wav'))
  assert.ok(music().length === 1 && music()[0].preload === 'auto' && music()[0].paused, 'a WAV, loaded as the HUD starts')
  a.scope.openIntro()
  assert.equal(music().length, 1, 'the start page plays the title music')
  const m = music()[0]
  assert.ok(m.loop && !m.paused && m.volume === 0.8, 'looping, at 80%')
  a.scope.openIntro()
  assert.equal(m.plays, 1, 'not started twice')
  a.scope.closeIntro()
  assert.ok(!m.paused, 'closing the page does not cut it off')
  const fade = () => { while (a.timeouts.length) a.timeouts.shift().fn() }
  a.timeouts.shift().fn()
  assert.ok(!m.paused && m.volume < 0.8 && m.volume > 0.75, 'it fades down')
  let ticks = 1
  while (a.timeouts.length) { a.timeouts.shift().fn(); ticks++ }
  assert.equal(ticks, 60, 'over six seconds')
  assert.ok(m.paused && m.volume === 0.8, 'then stops, ready at 80% for next time')
  a.scope.openIntro()
  assert.ok(!m.paused && music().length === 1, 'plays again when it opens again')
  a.scope.closeIntro(); a.timeouts.shift().fn(); a.scope.openIntro()
  assert.ok(!m.paused && m.volume === 0.8, 'opened again mid-fade: back to full volume')
  fade()
  assert.ok(!m.paused && m.volume === 0.8, 'and the old fade does not stop it')
  assert.ok(html.includes('toggleMusic()') && html.includes("Music: {{music.on ? 'On' : 'Off'}}"), 'the start page has the switch')
  a.scope.toggleMusic()
  assert.ok(m.paused && a.scope.music.on === false, 'Music: Off stops it')
  a.scope.closeIntro(); a.scope.openIntro()
  assert.ok(m.paused, 'and it stays off')
  const b = app(storage, undefined, { Audio })
  assert.equal(b.scope.music.on, false, 'remembered after a restart')
  b.scope.toggleMusic()
  assert.equal(storage['earthFreight.titleMusic'], 'on', 'and turned back on')
})
test('Title music never gets stuck: it stops with the start page whatever closed it, and two HUDs share one player', () => {
  const made = []
  class Audio {
    constructor(src) { this.src = src; this.paused = true; made.push(this) }
    load() {} play() { this.paused = false; return { catch() {} } } pause() { this.paused = true }
  }
  const run = a => { while (a.timeouts.length) a.timeouts.shift().fn() }
  const music = () => made.filter(x => x.src.endsWith('/title_music.wav'))
  const a = app(undefined, undefined, { Audio })
  a.scope.openIntro()
  const m = music()[0]
  a.scope.intro.open = false                       // closed without closeIntro
  a.advance(3000); run(a)
  assert.ok(m.paused && m.volume === 0.8, 'the next heartbeat fades it out')
  // A second script on the same page, as when the mod loads again without closing the old HUD.
  const window = {}
  const old = app(undefined, undefined, { Audio, window })
  old.scope.openIntro()
  const count = music().length, shared = music().at(-1)
  assert.ok(!shared.paused)
  const fresh = app(undefined, undefined, { Audio, window })
  assert.equal(music().length, count, 'the new HUD takes over the same player')
  run(fresh)
  fresh.advance(3000); run(fresh)
  assert.ok(shared.paused, 'and stops music its own start page did not ask for')
  old.advance(3000); run(old)
  assert.ok(shared.paused, 'the old HUD does not start it again')
  fresh.scope.openIntro()
  old.handlers.$destroy()
  assert.ok(!shared.paused, 'closing the old HUD leaves the new one its music')
  // Anything going wrong as a HUD closes still stops the music.
  fresh.scope.data = null
  try { fresh.handlers.$destroy() } catch (e) {}
  assert.ok(shared.paused, 'closing the HUD stops it')
})
test('Gate sound: plays once each time a depot gate near the player starts to open', () => {
  const played = [], made = []
  class Audio { constructor(src) { this.src = src; this.loaded = 0; made.push(this) } load() { this.loaded++ } play() { played.push(this); return { catch() {} } } }
  const a = app(undefined, undefined, { Audio })
  assert.equal(made.filter(x => x.src.endsWith('/gate_open.wav')).length, 1, 'loaded as the HUD starts')
  a.state({ state: 'READY', arrived: true, gateSound: 2 })
  assert.equal(played.length, 0, 'the first count is old news')
  a.state({ state: 'READY', arrived: true, gateSound: 3 })
  assert.equal(played.length, 1, 'a gate opening: the sound plays')
  assert.equal(played[0].src, '/ui/modules/apps/TruckingCareerDC/gate_open.wav')
  a.state({ state: 'READY', arrived: true, gateSound: 3 })
  assert.equal(played.length, 1, 'no change: no sound')
})
test('Hover Rhino sounds: the hum loops while it flies; each thrust press restarts its sound, and let go it fades', () => {
  const made = []
  class Audio {
    constructor(src) { this.src = src; this.paused = true; this.plays = 0; this.currentTime = 0; made.push(this) }
    load() {} play() { this.paused = false; this.plays++; return { catch() {} } } pause() { this.paused = true }
  }
  const a = app(undefined, undefined, { Audio })
  const one = name => made.filter(x => x.src.endsWith('/' + name))
  assert.equal(one('rhino_thrust_up.wav').length, 1, 'thrust up loaded as the HUD starts')
  assert.equal(one('rhino_thrust_down.wav').length, 1, 'thrust down too')
  a.state({ state: 'READY', arrived: true, heli: { hired: { stage: 'spawning' } } })
  assert.equal(one('rhino_hover.wav').length, 0, 'no hum before it flies')
  a.state({ state: 'READY', arrived: true, heli: { truck: true, hired: { stage: 'flying', hum: true } } })
  const hum = one('rhino_hover.wav')[0]
  assert.ok(hum && hum.loop && !hum.paused, 'the hum loops while it flies')
  a.state({ state: 'READY', arrived: true, heli: { truck: true, hired: { stage: 'flying', hum: true } } })
  assert.equal(hum.plays, 1, 'and is not restarted on every update')
  const up = one('rhino_thrust_up.wav')[0], down = one('rhino_thrust_down.wav')[0]
  a.handlers.EarthFreightRhinoThrust({}, { which: 'up', held: true })
  assert.ok(!up.paused && up.plays === 1, 'Thrust up pressed: its sound plays')
  up.currentTime = 3
  a.handlers.EarthFreightRhinoThrust({}, { which: 'up', held: false })
  a.handlers.EarthFreightRhinoThrust({}, { which: 'up', held: true })
  assert.equal(up.plays, 2, 'each press starts it again'); assert.equal(up.currentTime, 0, 'from the beginning')
  a.handlers.EarthFreightRhinoThrust({}, { which: 'down', held: true })
  assert.ok(!down.paused, 'Thrust down pressed: its sound plays')
  const fades = a.timeouts.length
  assert.ok(fades > 0, 'and Thrust up fades out')
  for (let i = 0; i < 50 && a.timeouts.length; i++) a.timeouts.shift().fn()
  assert.ok(up.paused, 'faded to a stop'); assert.ok(!down.paused, 'Thrust down carries on')
  a.handlers.EarthFreightRhinoThrust({}, { which: 'down', held: false })
  for (let i = 0; i < 50 && a.timeouts.length; i++) a.timeouts.shift().fn()
  assert.ok(down.paused, 'let go: it fades to a stop')
  assert.equal(a.scope.rhinoThrusts(), 3, 'three presses')
  a.state({ state: 'READY', arrived: true, heli: { installed: true } })
  assert.ok(hum.paused, 'back in the car: the hum stops')
})
test('Waler: the Heli button and the Shop say Hire EF-2 Waler, and the hired card shows its keys', () => {
  const a = app()
  const heli = a.scope.tabs.find(t => t.id === 'heli')
  assert.equal(a.scope.tabLabel(heli, { heli: { installed: true } }), 'Heli', 'the Bell 407: Heli')
  assert.equal(a.scope.tabLabel(heli, { heli: { packhorse: true } }), 'Hire EF-2 Waler', 'the Waler')
  assert.equal(a.scope.tabLabel(heli, { heli: { truck: true } }), 'Rhino Fly', 'the Hover Rhino: Rhino Fly')
  assert.equal(a.scope.tabLabel(a.scope.tabs.find(t => t.id === 'relocate'), { heli: { truck: true } }), 'Relocate', 'others as they are')
  const html = readFileSync(new URL('../mod/earth_freight/ui/modules/apps/TruckingCareerDC/app.html', import.meta.url), 'utf8')
  assert.match(html, /\{\{tabLabel\(t, data\)\}\}/, 'the page buttons use it')
  const tile = html.slice(html.indexOf('ef-shop-strip">'), html.indexOf('Parking bays<span>'))
  assert.match(tile, /ng-if="data\.heli\.packhorse && !data\.heli\.hired"[^>]*ng-click="hireHeli\(\)" ng-disabled="!data\.heli\.hireAllowed"/, 'a tile in the Shop hires it')
  assert.match(tile, /'Confirm hire' : 'Hire EF-2 Waler'/); assert.match(tile, /\$\{\{data\.heli\.fee/, 'with its price')
  assert.match(html, /'Hire EF-2 Waler' : data\.heli\.truck/); assert.match(html, /ef-packhorse-keys[^]{0,300}arrow keys/)
  const keys = html.slice(html.indexOf('ef-rhino-keys'), html.indexOf('ef-rhino-keys') + 700)
  assert.match(keys, /Thrust up \(Hover Rhino\)/); assert.match(keys, /Thrust down \(Hover Rhino\)/); assert.match(keys, /Gameplay/)
})
test('Jahash: its own buttons in the Shop and beside Relocate hire it, and its hired card shows its keys', () => {
  const a = app()
  const plane = { hireAllowed: false, runwayMetres: 300 }
  a.state({ state: 'READY', arrived: true, heli: { packhorse: true, installed: true, plane } })
  assert.equal(a.scope.tabLabel(a.scope.tabs.find(t => t.id === 'plane'), a.scope.data), 'Hire EF-3 Jahash')
  a.scope.hirePlane()
  assert.ok(!a.commands.some(c => c.includes('hireHeli')), 'nothing sent while it is not allowed')
  a.state({ state: 'READY', arrived: true, heli: { packhorse: true, installed: true, plane: { ...plane, hireAllowed: true } } })
  a.scope.hirePlane()
  assert.ok(a.commands.includes(fixed("hireHeli('plane')")), 'hire sent')
  a.scope.setTab('route')
  a.state({ state: 'READY', arrived: true, heli: { packhorse: true, hired: { plane: true, stage: 'flying', car: {} } }, beacon: { pickup: {} } })
  assert.equal(a.scope.tab, 'plane', 'the hire opens its tab')
  assert.equal(a.scope.tabAlert('plane'), true, 'a beacon marks it'); assert.equal(a.scope.tabAlert('heli'), false)
  const tile = html.slice(html.indexOf('ef-shop-strip">'), html.indexOf('Parking bays<span>'))
  assert.match(tile, /ng-if="data\.heli\.plane && !data\.heli\.hired"[^>]*ng-click="hirePlane\(\)" ng-disabled="!data\.heli\.plane\.hireAllowed"/, 'a tile in the Shop')
  assert.match(html, /ef-hire-plane[^]{0,2500}'Confirm hire' : 'Hire EF-3 Jahash'/); assert.match(html, /ef-jahash-keys[^]{0,300}starts the engine/)
})
test('Rocket: its own buttons in the Shop and beside Relocate hire it, and its hired card shows its keys', () => {
  const a = app()
  a.state({ state: 'READY', arrived: true, heli: { packhorse: true, installed: true, rocket: { hireAllowed: false } } })
  assert.equal(a.scope.tabLabel(a.scope.tabs.find(t => t.id === 'rocket'), a.scope.data), 'Hire EF-4 Rocket')
  a.scope.hireRocket()
  assert.ok(!a.commands.some(c => c.includes('hireHeli')), 'nothing sent while it is not allowed')
  a.state({ state: 'READY', arrived: true, heli: { packhorse: true, installed: true, rocket: { hireAllowed: true } } })
  a.scope.hireRocket()
  assert.ok(a.commands.includes(fixed("hireHeli('rocket')")), 'hire sent')
  a.scope.setTab('route')
  a.state({ state: 'READY', arrived: true, heli: { packhorse: true, hired: { rocket: true, stage: 'flying', car: {} } }, beacon: { pickup: {} } })
  assert.equal(a.scope.tab, 'rocket', 'the hire opens its tab')
  assert.equal(a.scope.tabAlert('rocket'), true, 'a beacon marks it'); assert.equal(a.scope.tabAlert('heli'), false)
  const tile = html.slice(html.indexOf('ef-shop-strip">'), html.indexOf('Parking bays<span>'))
  assert.match(tile, /ng-if="data\.heli\.rocket && !data\.heli\.hired"[^>]*ng-click="hireRocket\(\)" ng-disabled="!data\.heli\.rocket\.hireAllowed"/, 'a tile in the Shop')
  assert.match(html, /ef-hire-rocket[^]{0,2500}'Confirm hire' : 'Hire EF-4 Rocket'/); assert.match(html, /ef-rocket-keys[^]{0,300}lights the engines/)
})
test('Cha-ching: plays once for each time the game counts money in, never for the count a fresh HUD first sees', () => {
  const played = [], made = []
  class Audio { constructor(src) { this.src = src; this.loaded = 0; made.push(this) } load() { this.loaded++ } play() { played.push(this); return { catch() {} } } }
  const a = app(undefined, undefined, { Audio })
  assert.equal(made.filter(x => x.src.endsWith('/cha_ching.wav')).length, 1, 'loaded as the HUD starts')
  a.state({ state: 'READY', arrived: true, cashSound: 2 })
  assert.equal(played.length, 0, 'the first count is old news')
  a.state({ state: 'READY', arrived: true, cashSound: 2 })
  assert.equal(played.length, 0, 'no change: no sound')
  a.state({ state: 'READY', arrived: true, cashSound: 3 })
  assert.equal(played.length, 1, 'money in: cha-ching')
  assert.equal(played[0].src, '/ui/modules/apps/TruckingCareerDC/cha_ching.wav')
  assert.equal(a.scope.cashIns(), 1)
  assert.equal(made.filter(x => x.src.endsWith('/cha_ching.wav')).length, 1, 'the same sound reused')
})
test('EMP charged: plays when the EMP button goes from charging to ready, for the player and the admin robber', () => {
  const played = []
  class Audio { constructor(src) { this.src = src } load() {} play() { played.push(this.src); return { catch() {} } } }
  const a = app(undefined, undefined, { Audio })
  const chase = emp => ({ state: 'DRIVING', arrived: false, thief: { phase: 'chasing', emp } })
  a.state(chase({ ready: true }))
  assert.equal(played.length, 0, 'a chase that starts ready: nothing to announce')
  a.state(chase({ ready: false, chargeLeft: 20 }))
  a.state(chase({ ready: false, chargeLeft: 1 }))
  assert.equal(played.length, 0, 'still charging: quiet')
  a.state(chase({ ready: true }))
  assert.deepEqual(played, ['/ui/modules/apps/TruckingCareerDC/emp_charged.wav'], 'full charge: the sound plays once')
  a.state(chase({ ready: true }))
  assert.equal(played.length, 1, 'stays ready: no repeat')
  a.state({ state: 'DRIVING', arrived: false, admin: { drive: { emp: { ready: false, chargeLeft: 3 } } } })
  a.state({ state: 'DRIVING', arrived: false, admin: { drive: { emp: { ready: true } } } })
  assert.equal(played.length, 2, 'the admin robber hears it too')
  assert.equal(a.scope.empCharges(), 2)
  const fresh = app(undefined, undefined, { Audio })
  fresh.state(chase({ ready: true }))
  assert.equal(played.length, 2, 'a rebuilt HUD that first sees a ready EMP stays quiet')
})
test('A new Mayday call, base theft or robber hit closes the desk, so its card under the dash is seen', () => {
  const panel = { scrollTop: 400, scrolls: [], scrollTo(o) { this.scrolls.push(o); this.scrollTop = o.top } }
  const deskPage = { querySelector: q => (q === '.ef-panel' ? panel : null) }
  const a = app(undefined, [{ querySelector: q => (q === '.ef-desk' ? deskPage : null) }])
  const call = { round: 3, open: true, name: 'Gobi Desert', reward: 80000, edges: [], secondsLeft: 3600 }
  a.state({ state: 'READY', arrived: true }); a.scope.openDesk()
  a.state({ state: 'READY', arrived: true, mayday: call })
  assert.equal(a.scope.desk.open, false, 'a new Mayday call: the desk closes')
  assert.equal(panel.scrollTop, 0, 'and its page goes back to the top')
  assert.equal(panel.scrolls[0].behavior, 'smooth', 'smoothly')
  a.scope.openDesk()
  a.state({ state: 'READY', arrived: true, mayday: call })
  assert.equal(a.scope.desk.open, true, 'the same call: the player can open it again')
  a.state({ state: 'READY', arrived: true, mayday: call, thief: { phase: 'stolen', amount: 1000 } })
  assert.equal(a.scope.desk.open, false, 'a thief at the base: closed')
  a.scope.openDesk()
  a.state({ state: 'READY', arrived: true, mayday: call, thief: { phase: 'stolen', amount: 1000 } })
  assert.equal(a.scope.desk.open, true, 'and only once')
  a.state({ state: 'DRIVING', arrived: false, mayday: call })
  a.state({ state: 'DRIVING', arrived: false, mayday: call, thief: { road: true, phase: 'chasing', amount: 1000 } })
  assert.equal(a.scope.desk.open, false, 'a road robber\'s hit: closed')
  assert.equal(a.scope.toTops(), 3)
  const b = app()
  b.state({ state: 'READY', arrived: true, mayday: { ...call, round: 4 } })
  assert.equal(b.scope.toTops(), 0, 'with the desk closed, the card shows by itself')
})
test('Mayday Rescue card: not for a won call, a run, or over the start page, and a minimised Mayday tab does not hide it', () => {
  const a = app()
  const call = { round: 3, open: true, name: 'Gobi Desert', reward: 80000, edges: [], secondsLeft: 3600 }
  a.state({ state: 'READY', arrived: true, mayday: { ...call, open: false, winner: 'Sam' } })
  assert.equal(a.scope.maydayCard(), false, 'a won call: no card')
  a.state({ state: 'READY', arrived: true, mayday: { ...call, running: { edge: 'North', seconds: 4 } } })
  assert.equal(a.scope.maydayCard(), false, 'on a run: no card')
  assert.equal(a.scope.tab, 'mayday', 'the run opened the tab')
  a.scope.setTab('route')
  a.scope.intro.open = true
  a.state({ state: 'READY', arrived: true, mayday: { ...call, round: 4 } })
  assert.equal(a.scope.maydayCard(), false, 'waits for the start page')
  assert.equal(a.scope.maydayAlerts(), 0, 'and so does the sound')
  a.scope.intro.open = false
  a.state({ state: 'READY', arrived: true, mayday: { ...call, round: 4 } })
  assert.equal(a.scope.maydayCard(), true, 'then shows')
  assert.equal(a.scope.maydayAlerts(), 1, 'without Audio the chime stands in')
  assert.equal(a.scope.chimes(), 1)
  // Left on the Mayday tab with the desk closed, a new call still gets its card.
  a.scope.setTab('mayday')
  a.state({ state: 'READY', arrived: true, mayday: { ...call, round: 5 } })
  assert.equal(a.scope.maydayCard(), true, 'desk closed on the Mayday tab: still a card')
  // It hangs under the dash, and the away card's Mayday line makes way for it.
  assert.ok(corner.includes('ng-if="maydayCard(data)"'), 'under the dash')
  for (const part of ['Open Mayday Rescue', 'Not now', 'closeMaydayCard()', 'openMaydayCard()', 'data.mayday.problem', 'until(data.mayday.secondsLeft)'])
    assert.ok(corner.includes(part), part)
  assert.ok(html.includes('data.mayday.open && !maydayCard(data)'), 'no double mention on the away card')
})
test('Relocate to a player: a Join button for each player, sent by number only, and the opt-out', () => {
  const a = app()
  const relocate = html.slice(html.indexOf(`ng-if="tab === 'relocate'"`), html.indexOf(`ng-if="tab === 'home'"`))
  for (const part of ['Relocate to a player', 'findPlayer(p)', 'Let other players relocate to me']) assert.ok(relocate.includes(part), part)
  const sam = { id: 0, name: 'Sam', allowed: true }
  a.state({ state: 'READY', arrived: true, shipping: { players: { list: [sam], findable: true } } })
  a.commands.length = 0
  a.scope.findPlayer(sam)
  a.scope.findPlayer({ id: 2, allowed: false })
  a.scope.findPlayer({ id: '1); evil(', allowed: true })
  a.scope.setFindable(false)
  assert.deepEqual(a.commands.map(c => c.replace(/^if earthFreight_core then earthFreight_core\.| end$/g, '')),
    ['findPlayer(0)', 'setFindable(false)'])
})
test('Admin robber: the Route tab list sends Rob by number only, and his EMP and Stop only while they are allowed', () => {
  const a = app()
  const route = html.slice(html.indexOf('Road robbers'), html.indexOf(`ng-if="tab === 'garage'"`))
  for (const part of ['Admin robber', 'adminRob(p)', 'ng-if="data.admin && !data.admin.drive && !townQuiet(data)"']) assert.ok(route.includes(part), part)
  assert.ok(html.includes('<div ng-if="data.admin.drive"') && html.includes('YOU ARE THE ROBBER'), 'his own panel while robbing')
  const sam = { id: 3, name: 'Sam', allowed: true }
  a.state({ state: 'READY', arrived: true, admin: { targets: [sam] } })
  a.commands.length = 0
  a.scope.adminRob(sam)
  a.scope.adminRob({ id: 4, allowed: false })
  a.scope.adminRob({ id: '1); evil(', allowed: true })
  a.scope.adminStop()
  a.scope.adminEmp()
  a.state({ state: 'READY', arrived: true, admin: { targets: [], drive: { stage: 'ready', name: 'Sam', stopAllowed: true, emp: { ready: false, chargeLeft: 12, charged: 40 } } } })
  a.scope.adminEmp()
  a.scope.adminStop()
  a.state({ state: 'READY', arrived: true, admin: { targets: [], drive: { stage: 'ready', name: 'Sam', stopAllowed: true, emp: { ready: true, charged: 100 } } } })
  a.scope.adminEmp()
  assert.ok(html.includes('ng-click="adminEmp()"'), 'his own EMP button while robbing')
  assert.deepEqual(a.commands.map(c => c.replace(/^if earthFreight_core then earthFreight_core\.| end$/g, '')),
    ['adminRob(3)', 'adminStop()', 'adminEmp()'])
})
test('Play online shows whether the server is up and how many are on it, from its stats', async () => {
  const asked = []
  let answer = { ok: true, json: async () => ({ updated: '2026-11-10T18:44:23Z', server: { name: 'WW Trucking Career | MadMerick', online: true, maxPlayers: 20 },
    players: [{ name: 'A' }, { name: 'B' }], season: { number: 1, day: 2, truckers: 10 } }) }
  const now = Date.parse('2026-11-10T18:50:00Z')
  const a = app(null, null, { fetch: url => { asked.push(url); return Promise.resolve(answer) }, Date: { now: () => now, parse: Date.parse } })
  assert.equal(a.scope.server.status, 'checking')
  a.scope.openIntro()
  await new Promise(r => setImmediate(r))
  assert.deepEqual(asked.filter(u => !u.endsWith('/help.txt')), ['https://raw.githubusercontent.com/MadMerick01/trucking-server-stats/main/status.json'])
  assert.equal(a.scope.server.status, 'online')
  assert.equal(a.scope.server.players, 2); assert.equal(a.scope.server.max, 20); assert.equal(a.scope.server.season, 1)
  assert.equal(a.scope.server.name, 'WW Trucking Career | MadMerick')
  a.scope.toggleOnline()
  assert.equal(asked.filter(u => !u.endsWith('/help.txt')).length, 1, 'asked at most once a minute')
  const read = a.scope.readServer
  assert.equal(read({ updated: '2026-11-10T18:20:00Z', server: { online: true } }, now).status, 'offline', 'stats older than 15 minutes')
  assert.equal(read({ updated: '2026-11-10T18:49:00Z', server: { online: true }, sample: true }, now).status, 'offline', 'the sample is not the server')
  assert.equal(read(null, now).status, 'offline')
  assert.equal(read({ server: { name: 'x'.repeat(200), maxPlayers: -3 } }, now).name.length, 60)
  assert.equal(read({ server: { name: '^l^fA WW Trucking Career | MadMerick' } }, now).name, 'A WW Trucking Career | MadMerick', 'no BeamMP colour codes')
})
test('Play online says when the status cannot be reached, and opens its two links', async () => {
  const a = app(null, null, { fetch: () => Promise.reject(new Error('offline')) })
  a.scope.openIntro()
  await new Promise(r => setImmediate(r))
  assert.equal(a.scope.server.status, 'unknown')
  a.scope.openLink('server')
  assert.equal(a.commands.at(-1), 'if openWebBrowser then openWebBrowser("https://madmerick01.github.io/BeamNG-Worldwide-Trucking-Career-Dangerous-Contracts/") end setClipboard("https://madmerick01.github.io/BeamNG-Worldwide-Trucking-Career-Dangerous-Contracts/")')
  a.scope.openLink('discord')
  assert.match(a.commands.at(-1), /openWebBrowser\("https:\/\/discord\.gg\/eYJCfXNGbP"\)/)
  const count = a.commands.length
  a.scope.openLink('");x("')
  assert.equal(a.commands.length, count, 'only the two fixed links')
  const page = html.slice(html.indexOf('class="ef-start"'), html.indexOf('<div ng-if="!hud.minimised && !intro.open">'))
  for (const part of ['PLAY ONLINE', 'OFFLINE CAREER', 'ng-click="toggleOnline()"', "openLink('server')", "openLink('discord')", 'ng-if="!data.online"']) assert.ok(page.includes(part), part)
})
test('the While you were away card: places read as 1st, 2nd, 3rd, and Got it closes it in the game', () => {
  const a = app()
  assert.deepEqual([1, 2, 3, 4, 11, 12, 13, 21, 22, 101, 112].map(a.scope.ordinal),
    ['1st', '2nd', '3rd', '4th', '11th', '12th', '13th', '21st', '22nd', '101st', '112th'])
  assert.equal(a.scope.ordinal(0), '')
  a.scope.dismissAway()
  assert.equal(a.commands.at(-1), fixed('dismissAway()'))
  assert.ok(html.includes('WHILE YOU WERE AWAY') && html.includes('ng-click="dismissAway()"'), 'the card and its button')
})
test('Buy MadMerick a coffee sits at the top of the dash and at the foot of Dispatch, and copies the Ko-fi link without opening anything', () => {
  const a = app()
  const count = a.commands.length
  a.scope.copySupport()
  assert.equal(a.commands.length, count + 1, 'one command')
  assert.equal(a.commands.at(-1), 'setClipboard("https://ko-fi.com/madmerick")')
  assert.equal(a.scope.hud.supportCopied, true)
  const rail = desk.slice(desk.indexOf('ng-repeat="p in mainPages"'), desk.indexOf('class="ef-panel"'))
  assert.ok(rail.indexOf('openIntro()') < rail.indexOf('ng-click="copySupport()"'), 'at the foot of the desk\'s side, under the profile')
  const dash = html.slice(html.indexOf('class="ef-dash"'), html.indexOf('class="ef-corner"'))
  const menu = dash.slice(dash.indexOf('class="ef-dmenu"'))
  assert.ok(!menu.includes('copySupport()') && menu.includes('ng-click="save()"') && menu.includes('ng-click="help()"'), 'no longer in the dash\'s ⋯ menu')
  const strip = dash.indexOf('class="ef-dsupport"')
  assert.ok(strip >= 0 && strip < dash.indexOf('title="Your money"'), 'a strip at the top of the dash, above the money')
  assert.ok(dash.slice(strip, dash.indexOf('class="ef-dtop"')).includes('ng-click="copySupport()"'), 'its button copies the link')
  assert.ok(!dash.includes('A TRUCKING CAREER'), 'the dash has no title bar')
  assert.equal(html.split('copySupport()').length, 3, 'on the HUD and the desk, nowhere else')
  for (const part of ['This mod will always be free to play', 'Buy MadMerick a coffee', 'Ko-fi link copied', 'Paste it into your web browser. Thank you!']) assert.ok(html.includes(part), part)
})
test('Radio tab: opens the radio page in the browser, shows what it plays, and copies only its address', () => {
  const a = app()
  a.scope.data = { state: 'TRUCK_IDLE' }
  a.scope.openRadio()
  assert.ok(!a.commands.includes(fixed('openRadio()')), 'nothing without the radio')
  a.scope.data = { state: 'TRUCK_IDLE', radio: { on: true, url: 'http://127.0.0.1:47170/radio', playing: 'Lithgow FM', open: true } }
  a.scope.openRadio()
  assert.equal(a.commands.at(-1), fixed('openRadio()'))
  a.scope.copyRadio()
  assert.equal(a.commands.at(-1), 'setClipboard("http://127.0.0.1:47170/radio")')
  const count = a.commands.length
  a.scope.data.radio.url = 'http://evil.example/radio")x("'
  a.scope.copyRadio()
  assert.equal(a.commands.length, count, 'only the radio address')
  const panel = html.slice(html.indexOf(`ng-if="tab === 'radio'"`), html.indexOf(`ng-if="tab === 'heli' || tab === 'plane' || tab === 'rocket'"`))
  for (const part of ['openRadio()', 'copyRadio()', 'data.radio.playing', 'Open radio', "help('extras')"]) assert.ok(panel.includes(part), part)
  assert.ok(help.includes('Radio Browser'), 'the help page says where the stations come from')
})

// The HUD gets a fresh copy of the state up to four times a second. A list of rows without track by
// throws its rows away and draws new ones each time, so a click that straddles an update lands on
// a row that is gone and does nothing (the Book buttons on the Relocate tab missed about half the time).
test('every list of rows with a button keeps its rows between updates', () => {
  const open = /<(\w+)\b[^>]*\sng-repeat="([^"]+)"[^>]*>/g
  const missing = []
  let m
  while ((m = open.exec(html))) {
    if (!/\bin data\./.test(m[2])) continue
    // The row's own markup: up to the tag that closes it.
    let depth = 0, end = html.length
    const tags = new RegExp('<(/?)' + m[1] + '\\b[^>]*?(/?)>', 'g')
    tags.lastIndex = m.index
    for (let t; (t = tags.exec(html));) {
      if (t[1]) depth--
      else if (!t[2]) depth++
      if (depth === 0) { end = tags.lastIndex; break }
    }
    const row = html.slice(m.index, end)
    if (/ng-click|ng-model/.test(row) && !/\btrack by\b/.test(m[2])) missing.push(m[2])
  }
  assert.deepEqual(missing, [])
})

test('Time Trials tab: the free race car, races a track and runs the run buttons only when Lua allows them', () => {
  const a = app()
  const panel = html.slice(html.indexOf(`ng-if="tab === 'trials'"`), html.indexOf(`ng-if="tab === 'heli' || tab === 'plane' || tab === 'rocket'"`))
  assert.ok(!html.includes('buyRaceCar'), 'nothing to buy: the race car is free')
  for (const part of ['raceTrack(tr)', 'trialBack()', "help('trials')", 'Last week', 'Race this track', 'data.trials.paused'])
    assert.ok(panel.includes(part), part + ' on the Time Trials tab')
  // No other mod's code or credit, and none of its track maker: Make a track is our own builder.
  for (const part of ['logicbox', 'WillTheConker', 'Time Trials for BeamNG.Earth', 'makerAdd()'])
    assert.ok(!html.includes(part), part + ' is gone')
  for (const part of ['Make a track', "builderStart('sprint')", "builderDo('builderTest')", "builderDo('builderSend')"])
    assert.ok(panel.includes(part), part + ' on the Time Trials tab')
  // A run's buttons hang under the dash, where the player is looking while they drive.
  const runCard = corner.slice(corner.indexOf('ng-if="data.trials.run"'))
  for (const part of ['trialStart()', 'trialAbort()', 'trialAgain()', 'trialRepair()', 'trialBack()']) assert.ok(runCard.includes(part), part + ' on the run card')
  const track = { id: 'pikes', name: 'Pikes Peak', km: 19.9, raceAllowed: false }
  const trials = { car: { name: 'ETK I-Series race car', owned: true }, tracks: [track] }
  a.state({ state: 'READY', trials })
  let count = a.commands.length
  a.scope.raceTrack(track); a.scope.trialStart(); a.scope.trialAbort(); a.scope.trialAgain(); a.scope.trialRepair(); a.scope.trialBack()
  assert.equal(a.commands.length, count, 'nothing allowed, nothing sent')
  a.scope.raceTrack({ ...track, raceAllowed: true }); assert.equal(a.commands.at(-1), fixed('raceTrack("pikes")'))
  count = a.commands.length
  a.scope.raceTrack({ id: 'x") os.exit() ("', raceAllowed: true }); assert.equal(a.commands.length, count, 'only plain track ids')
  const run = { state: 'approach', startAllowed: true, againAllowed: true, repairAllowed: true, stopAllowed: false }
  a.state({ state: 'READY', trials: { ...trials, inCar: true, run } })
  a.scope.trialStart(); assert.equal(a.commands.at(-1), fixed('trialStart()'))
  a.scope.trialAgain(); assert.equal(a.commands.at(-1), fixed('trialAgain()'))
  a.scope.trialRepair(); assert.equal(a.commands.at(-1), fixed('trialRepair()'))
  a.scope.trialBack(); assert.equal(a.commands.at(-1), fixed('trialBack()'))
  count = a.commands.length
  a.scope.trialAbort(); assert.equal(a.commands.length, count, 'no stop before the run starts')
  a.state({ state: 'READY', trials: { ...trials, inCar: true, run: { ...run, state: 'running', stopAllowed: true } } })
  a.scope.trialAbort(); assert.equal(a.commands.at(-1), fixed('trialAbort()'))
  // Player tracks: Race and stars only when Lua allows them, and only for a player track's id.
  for (const part of ['Player tracks', 'reviewTrack(t)', 'rateTrack(t, n)', 'Weekly pick', 'no prize'])
    assert.ok(panel.includes(part), part + ' on Player tracks')
  const rows = [{ id: 'c5', raceAllowed: true, canRate: true }, { id: 'c6', raceAllowed: false }, { id: 'turini', raceAllowed: true, canRate: true }]
  a.state({ state: 'READY', trials: { ...trials, community: { tracks: rows } } })
  a.scope.reviewTrack(rows[0]); assert.equal(a.commands.at(-1), fixed('reviewTrack("c5")'))
  a.scope.rateTrack(rows[0], 4); assert.equal(a.commands.at(-1), fixed('rateTrack("c5", 4)'))
  count = a.commands.length
  a.scope.reviewTrack(rows[1]); a.scope.reviewTrack(rows[2]); a.scope.rateTrack(rows[1], 3); a.scope.rateTrack(rows[2], 3)
  a.scope.rateTrack(rows[0], 9); a.scope.rateTrack(rows[0], '1); os.exit(')
  assert.equal(a.commands.length, count, 'nothing else is sent')
  // The admin card: only with Lua's admin view, and only track ids go into the calls.
  for (const part of ['Track pool (admin)', 'trialNext()', "trialPool('auto')", "help('trialadmin')", 'Use the random pick', 'adminPick(t)'])
    assert.ok(panel.includes(part), part + ' on the admin card')
  count = a.commands.length
  a.scope.trialPool('add', { id: 'c5' }); a.scope.trialNext()
  assert.equal(a.commands.length, count, 'no admin card, nothing sent')
  const admin = { tracks: [{ id: 'c5' }, { id: 'pikes' }, { id: 'bosch' }], next: { tracks: [{ id: 'pikes' }, { id: 'bosch' }, { id: 'turini' }] } }
  a.state({ state: 'READY', trials: { ...trials, admin } })
  assert.deepEqual([...a.scope.adminNext.ids], ['pikes', 'bosch', 'turini'], 'the boxes show next week\'s tracks')
  a.scope.trialPool('drop', { id: 'pikes' }); assert.equal(a.commands.at(-1), fixed('trialPool("drop", "pikes")'))
  a.scope.trialPool('auto'); assert.equal(a.commands.at(-1), fixed('trialPool("auto")'))
  a.scope.trialPool('on', { id: 'c5' }); assert.equal(a.commands.at(-1), fixed('trialPool("on", "c5")'), 'On this week')
  a.scope.trialPool('off', { id: 'pikes' }); assert.equal(a.commands.at(-1), fixed('trialPool("off", "pikes")'), 'Off this week')
  a.scope.adminPick({ id: 'c5' })
  assert.deepEqual([...a.scope.adminNext.ids], ['c5'], 'the first Next week press starts a new choice')
  a.scope.adminPick({ id: 'pikes' }); a.scope.adminPick({ id: 'turini' }); a.scope.adminPick({ id: 'turini' })
  assert.deepEqual([...a.scope.adminNext.ids], ['c5', 'pikes'], 'a second press unpicks it')
  a.scope.adminPick({ id: 'bosch' }); a.scope.adminPick({ id: 'turini' })
  assert.deepEqual([...a.scope.adminNext.ids], ['c5', 'pikes', 'bosch'], 'three at most')
  assert.equal(a.scope.adminPicked({ id: 'pikes' }), true)
  a.state({ state: 'READY', trials: { ...trials, admin } })
  assert.deepEqual([...a.scope.adminNext.ids], ['c5', 'pikes', 'bosch'], 'the admin\'s choice is kept while they pick')
  a.scope.trialNext(); assert.equal(a.commands.at(-1), fixed('trialNext("c5", "pikes", "bosch")'))
  count = a.commands.length
  a.scope.trialPool('add', { id: 'x"); os.exit(' }); a.scope.trialPool('nuke', { id: 'c5' })
  a.scope.adminNext.ids = ['c5', 'pikes', '"); os.exit("']; a.scope.trialNext()
  assert.equal(a.commands.length, count, 'nothing else is sent')
  // Road or Rally tyres, only when Lua allows them.
  assert.ok(html.includes('setRaceTyres(t)'), 'tyre buttons')
  count = a.commands.length
  a.state({ state: 'READY', trials: { ...trials, car: { owned: true, tyres: 'road' } } })
  a.scope.setRaceTyres({ id: 'rally' })
  assert.equal(a.commands.length, count, 'not while Lua says no')
  a.state({ state: 'READY', trials: { ...trials, car: { owned: true, tyres: 'road', tyresAllowed: true } } })
  a.scope.setRaceTyres({ id: 'rally' }); assert.equal(a.commands.at(-1), fixed('setRaceTyres("rally")'))
  count = a.commands.length
  a.scope.setRaceTyres({ id: '"); os.exit("' })
  assert.equal(a.commands.length, count, 'only Road or Rally')
  // The race look: GO! when the lights go green, the gap at a checkpoint, and the finish banner, each for a moment.
  for (const part of ['ef-light', 'GO!', 'FINISH', 'NEW BEST', 'ef-chequer', 'VS BEST', 'NO BEST YET']) assert.ok(html.includes(part), part + ' on screen')
  const runAt = r => a.state({ state: 'READY', trials: { ...trials, inCar: true, run: { total: 10, ...r } } })
  runAt({ state: 'staged', countdown: 1, next: 1 })
  assert.ok(!(a.scope.raceFx.now < a.scope.raceFx.goUntil), 'no GO! during the countdown')
  runAt({ state: 'running', next: 1 })
  assert.ok(a.scope.raceFx.now < a.scope.raceFx.goUntil, 'GO! when it starts')
  runAt({ state: 'running', next: 2, delta: 0.75 })
  assert.ok(a.scope.raceFx.now < a.scope.raceFx.deltaUntil, 'the gap pops when it changes')
  runAt({ state: 'finished', next: 10, result: { time: 99 } })
  assert.ok(a.scope.raceFx.now < a.scope.raceFx.finishUntil, 'the finish banner')
  assert.equal(a.scope.lapTime(48.02), '48.020'); assert.equal(a.scope.lapTime(192.408), '3:12.408'); assert.equal(a.scope.lapTime(null), '--')
  assert.equal(a.scope.weekLeft(3 * 86400 + 4 * 3600 + 60), '3 days 4 h'); assert.equal(a.scope.weekLeft(5 * 3600 + 12 * 60), '5 h 12 min')
})
test('Land Race and Leaderboard tab: copies the live page address, shows the race online, and only join steps in single player', () => {
  const a = app()
  const count = a.commands.length
  a.scope.copyLiveAddress()
  assert.equal(a.commands.length, count + 1, 'one command')
  assert.equal(a.commands.at(-1), 'setClipboard("https://madmerick01.github.io/BeamNG-Worldwide-Trucking-Career-Dangerous-Contracts/")', 'copies only, opens nothing')
  assert.equal(a.scope.intro.liveCopied, true)
  const panel = html.slice(html.indexOf(`ng-if="tab === 'race'"`), html.indexOf(`ng-if="tab === 'heli' || tab === 'plane' || tab === 'rocket'"`))
  const address = panel.indexOf('copyLiveAddress()'), online = panel.indexOf('ng-if="data.standings"'), single = panel.indexOf('ng-if="!data.online"')
  assert.ok(address >= 0 && address < online && online < single, 'the address on top, then the race, then single player')
  for (const part of ['Copy address', 'Land race', 'Season leaderboard', 'How to play online', 'The land race is online only'])
    assert.ok(panel.includes(part), part)
  for (const gone of ['Ship Day', 'Driving now', 'Live feed']) assert.ok(!panel.includes(gone), gone + ' is not on this tab')
  assert.ok(!panel.includes('fetch') && !panel.includes('checkServer'), 'nothing is fetched from the web')
  const st = { race: { win: 50, leader: 'Sam', leaderLand: 1.6 }, board: [{ rank: 1, name: 'Sam', wealth: 550950 }, { rank: 2, name: 'Me', wealth: 530800, mine: true }] }
  assert.equal(a.scope.raceSummary(st), 'Sam leads with 1.6% of 50%')
  assert.equal(a.scope.boardSummary(st), "you're 2nd, $20,150 behind Sam")
  assert.equal(a.scope.boardSummary({ board: [{ rank: 1, name: 'Sam', wealth: 1000 }], me: { rank: 14, wealth: 400, mine: true } }), "you're 14th, $600 behind Sam")
  assert.equal(a.scope.boardSummary({ board: [{ rank: 1, name: 'Sam', wealth: 1000 }] }), 'Sam leads, $1,000')
  assert.equal(a.scope.boardSummary({ waiting: true }), 'waiting for the server')
  assert.equal(a.scope.raceSummary({ race: {} }), 'nobody holds land yet')
  assert.equal(a.scope.landWidth(25, 50), '50%'); assert.equal(a.scope.landWidth(0, 50), '1%')
})
test('Fuel runs: the Town tab card loads a run and sets the GPS to the depot only when Lua allows it', () => {
  assert.match(html, /ng-click="takeFuelRun\(r\)"/)
  assert.match(html, /ng-click="gpsToDepot\(\)"/)
  assert.match(html, /ng-repeat="r in data\.fuelRuns\.runs track by r\.id"/)
  const a = app()
  const run = { id: 'fuelrun_gn123', to: 'Oberon', pay: 260000, units: 1200, allowed: false }
  const fuelRuns = { hub: { id: 'gn9', name: 'Richmond' }, runs: [run] }
  a.state({ state: 'READY', fuelRuns })
  let count = a.commands.length
  a.scope.takeFuelRun(run); a.scope.gpsToDepot()
  assert.equal(a.commands.length, count, 'refused when not allowed')
  a.state({ state: 'READY', gpsAllowed: true, fuelRuns: { ...fuelRuns, runs: [{ ...run, allowed: true }] } })
  a.scope.takeFuelRun({ ...run, allowed: true })
  assert.equal(a.commands.at(-1), fixed("takeFuelRun('fuelrun_gn123', 100)"), 'a full load unless the slider moved')
  a.scope.shares[run.id] = '40'
  a.scope.takeFuelRun({ ...run, allowed: true })
  assert.equal(a.commands.at(-1), fixed("takeFuelRun('fuelrun_gn123', 40)"), 'the share on the Load slider')
  assert.match(html, /ng-model="shares\[r\.id\]"/)
  a.scope.gpsToDepot()
  assert.equal(a.commands.at(-1), fixed('gpsToDepot()'))
  a.scope.gpsToRun(run)
  assert.equal(a.commands.at(-1), fixed("gpsToRun('fuelrun_gn123')"))
  count = a.commands.length
  a.scope.teleportToDepot()
  assert.equal(a.commands.length, count, 'no teleport unless Lua allows it')
  a.state({ state: 'READY', gpsAllowed: true, fuelRuns: { ...fuelRuns, teleportAllowed: true } })
  a.scope.teleportToDepot()
  assert.equal(a.commands.at(-1), fixed('teleportToDepot()'))
  assert.match(html, /ng-click="teleportToDepot\(\)"/)
  assert.match(html, /ng-click="gpsToRun\(r\)"/)
  count = a.commands.length
  a.scope.takeFuelRun({ ...run, id: "x'); evil(", allowed: true })
  assert.equal(a.commands.length, count, 'only plain ids')
})
test('Fuel runs: the HUD looks for a depot that suits loading fuel', () => {
  const a = app()
  const elements = [
    { type: 'node', id: 1, lat: 1, lon: 1, tags: { amenity: 'fuel', name: 'Truck Stop' } },
    { type: 'way', id: 2, center: { lat: 1, lon: 1 }, tags: { industrial: 'fuel_depot', name: 'Ampol Terminal' } },
    { type: 'node', id: 3, lat: 1, lon: 1, tags: { shop: 'supermarket', name: 'Coles' } }
  ]
  const list = a.scope.businessCandidates(elements, 'gn9:fuelhub', 'fuelhub')
  assert.equal(list.map(b => b.name).join('|'), 'Ampol Terminal|Truck Stop', 'a fuel terminal first, then a truck stop, never a shop')
  assert.equal(list[0].kind, 'terminal')
})
test('Base thief and road robber: a theft or a hit rings the Mayday alert once, but not for one a rebuilt HUD first sees', () => {
  const played = []
  class Audio { constructor(src) { this.src = src } play() { played.push(this); return { catch() {} } } }
  const theft = { phase: 'stolen', amount: 1000, bounty: 5000, secondsLeft: 600, chaseAllowed: true }
  let a = app(undefined, undefined, { Audio })
  a.state({ state: 'READY', arrived: true })
  a.state({ state: 'READY', arrived: true, thief: theft })
  assert.equal(played.length, 1, 'the alert plays as the theft starts')
  assert.equal(played[0].src, '/ui/modules/apps/TruckingCareerDC/mayday_alert.wav')
  a.state({ state: 'READY', arrived: true, thief: { ...theft, secondsLeft: 590 } })
  a.state({ state: 'READY', arrived: true, thief: { ...theft, phase: 'travelling' } })
  assert.equal(played.length, 1, 'only once for a theft')
  a.state({ state: 'READY', arrived: true })
  a.state({ state: 'READY', arrived: true, thief: { phase: 'chasing', road: true, amount: 1000 } })
  assert.equal(played.length, 2, 'a road robber\'s hit rings it too')
  a.state({ state: 'READY', arrived: true, thief: { phase: 'chasing', road: true, amount: 1000, distanceMetres: 50 } })
  assert.equal(played.length, 2, 'once')
  a = app(undefined, undefined, { Audio })
  a.state({ state: 'READY', arrived: true, thief: theft })
  assert.equal(played.length, 2, 'a rebuilt HUD stays quiet')
  assert.equal(a.scope.thiefCard(), true, 'but shows the card')
})
test('Robbery cards: the money in big letters, how it ended, and the admin robber card under the dash', () => {
  const a = app()
  const big = () => { const m = a.scope.robberyMoney(a.scope.data.thief); return m && { good: m.good, text: m.text } }
  a.state({ state: 'READY', arrived: true, thief: { phase: 'stolen', amount: 1000, bounty: 5000 } })
  assert.deepEqual(big(), { good: false, text: '-$1,000 TAKEN' }, 'taken')
  assert.equal(a.scope.thiefTitle(a.scope.data.thief), 'THIEF AT YOUR BASE')
  a.state({ state: 'READY', arrived: true, thief: { road: true, phase: 'chasing', amount: 1000, bounty: 20000 } })
  assert.equal(a.scope.thiefTitle(a.scope.data.thief), 'CATCH THE ROBBER')
  a.state({ state: 'READY', arrived: true, thief: { road: true, phase: 'caught', amount: 1000, bounty: 20000, paid: 21000 } })
  assert.equal(a.scope.thiefCard(), true, 'the card stays up once caught')
  assert.deepEqual(big(), { good: true, text: '+$21,000 WON BACK' }, 'won back')
  assert.equal(a.scope.thiefTitle(a.scope.data.thief), 'ROBBER CAUGHT')
  assert.equal(a.scope.robberyGood(a.scope.data.thief), true, 'a green card'); assert.equal(a.scope.hudAlert(), '', 'and no red dot')
  a.state({ state: 'READY', arrived: true, thief: { road: true, phase: 'over', outcome: 'escaped', amount: 1000 } })
  assert.equal(a.scope.thiefTitle(a.scope.data.thief), 'THE ROBBER GOT AWAY')
  assert.deepEqual(big(), { good: false, text: '-$1,000 GONE' }, 'gone')
  a.state({ state: 'READY', arrived: true, thief: { phase: 'over', outcome: 'dropped', amount: 1000, paid: 1000 } })
  assert.equal(a.scope.thiefTitle(a.scope.data.thief), 'THE THIEF DROPPED IT'); assert.deepEqual(big(), { good: true, text: '+$1,000 BACK' })
  a.state({ state: 'READY', arrived: true, thief: { phase: 'return', outcome: 'caught', amount: 1000, paid: 6000, returnAllowed: true } })
  assert.deepEqual(big(), { good: true, text: '+$6,000 WON BACK' }, 'and on the way back')
  a.state({ state: 'READY', arrived: true, thief: { phase: 'return', returnAllowed: true } })
  assert.equal(big(), null, 'nothing to say: no line')
  for (const part of ['class="ef-money"', '&#9888; YOU ARE THE ROBBER', 'ng-if="data.admin.drive"']) assert.ok(corner.includes(part), part)
  a.state({ state: 'READY', arrived: true, admin: { drive: { stage: 'ready', name: 'Sam' } } })
  assert.equal(a.scope.hudAlert(), 'bad', 'the admin robber: a red dot on the strip')
})
test('Base thief: the card shows while a theft is on, and Chase and EMP send fixed commands', () => {
  const a = app()
  a.state({ state: 'READY', arrived: true })
  assert.equal(a.scope.thiefCard(), false, 'no theft: no card')
  a.state({ state: 'READY', arrived: true, thief: { phase: 'stolen', amount: 1000, bounty: 5000, secondsLeft: 600, chaseAllowed: false } })
  assert.equal(a.scope.thiefCard(), true, 'a theft: the card')
  assert.equal(a.scope.hudAlert(), 'bad', 'and the minimised HUD is marked')
  a.commands.length = 0
  a.scope.thiefChase(); a.scope.empThief()
  assert.deepEqual(a.commands, [], 'nothing while Chase is not allowed and before the chase')
  a.scope.thiefLetGo()
  assert.deepEqual(a.commands, [fixed('thiefLetGo()')], 'Let them go, even when Chase is not allowed')
  a.commands.length = 0
  a.state({ state: 'READY', arrived: true, thief: { phase: 'stolen', amount: 1000, bounty: 5000, secondsLeft: 500, chaseAllowed: true } })
  a.scope.thiefChase()
  a.state({ state: 'READY', arrived: true, thief: { phase: 'chasing', amount: 1000, bounty: 5000, distanceMetres: 40, empMetres: 5, escapeMetres: 450 } })
  a.scope.empThief(); a.scope.thiefLetGo()
  assert.deepEqual(a.commands, [fixed('thiefChase()'), fixed('empThief()')], 'no Let them go once the chase is on')
  a.commands.length = 0
  // Chase in a parked car: by its slot, only when both Chase and that car are allowed.
  const cars = [{ index: 1, name: 'Pickup D15', allowed: true }, { index: 2, name: 'Moonhawk', allowed: false }]
  a.state({ state: 'READY', arrived: true, thief: { phase: 'stolen', amount: 1000, chaseAllowed: false, cars } })
  a.scope.thiefChaseIn(cars[0])
  a.state({ state: 'READY', arrived: true, thief: { phase: 'stolen', amount: 1000, chaseAllowed: true, cars } })
  a.scope.thiefChaseIn(cars[1]); a.scope.thiefChaseIn({ index: 1.5, allowed: true }); a.scope.thiefChaseIn(null)
  a.scope.thiefChaseIn(cars[0])
  assert.deepEqual(a.commands, [fixed('thiefChase(1)')], 'Chase in the allowed car only')
  assert.ok(html.includes('ng-click="thiefChaseIn(car)"'), 'a button for each parked car')
  a.commands.length = 0
  // No Get robbed or ROB ME button (MadMerick, 23 Nov): players farmed money with them.
  assert.equal(a.scope.getRobbed, undefined, 'no Get robbed command')
  assert.equal(a.scope.robMe, undefined, 'no ROB ME command')
  for (const part of ['getRobbed()', 'robMe()', '>Get robbed<', '>ROB ME<']) assert.ok(!html.includes(part), 'no ' + part)
  a.state({ state: 'READY', arrived: true, thief: { phase: 'return', job: true, returnAllowed: false, problem: 'Get back in your car first.' } })
  a.scope.thiefGoBack()
  a.state({ state: 'READY', arrived: true, thief: { phase: 'return', job: true, returnAllowed: true } })
  assert.equal(a.scope.thiefCard(), true, 'the way back shows on the card')
  a.scope.thiefGoBack()
  assert.deepEqual(a.commands, [fixed('thiefGoBack()')], 'Back to your job only when allowed')
  assert.ok(html.includes('ng-click="thiefGoBack()"'))
  for (const part of ['Base thief (trial)', 'Road robbers (single player only)']) assert.ok(html.includes(part), part)
  for (const part of ['arrowStyle(data.thief)', 'thiefTitle(data.thief)', 'ng-click="thiefChase()"', 'ng-click="empThief()"', 'escape with the money'])
    assert.ok(html.includes(part), part)
})

// The help page: one big window with every part of the game, its text in help.txt.
const helpApp = (storage) => app(storage || null, null, { fetch: url => Promise.resolve({ ok: true, text: () => Promise.resolve(help) }), Promise })
test('Make a track: buttons reach Lua only when it allows them, and a track name never breaks out of its quotes', () => {
  const a = app()
  a.state({ state: 'READY', trials: { car: { owned: true }, tracks: [], builder: { open: false, allowed: false, problem: 'No' } } })
  let n = a.commands.length
  a.scope.builderStart('sprint')
  assert.equal(a.commands.length, n, 'Make a sprint does nothing when Lua says no')
  a.state({ state: 'READY', trials: { car: { owned: true }, tracks: [], builder: { open: false, allowed: true } } })
  a.scope.builderStart('circuit')
  assert.ok(String(a.commands[a.commands.length - 1]).includes('builderStart("circuit")'), 'Make a circuit')
  a.state({ state: 'READY', trials: { car: { owned: true }, tracks: [], builder: { open: true, type: 'sprint', gates: [{ index: 1, width: 12 }], count: 1, inCar: true } } })
  n = a.commands.length
  a.scope.builderDo('builderDrop'); a.scope.builderDo('os.exit')
  assert.equal(a.commands.length, n + 1, 'Drop gate, and nothing that is not a builder button')
  assert.ok(String(a.commands[a.commands.length - 1]).includes('builderDrop()'), 'Drop gate')
  assert.equal(a.scope.cleanTrackName('Col "de" Turini\\ end') , 'Col de Turini end', 'quotes and backslashes are dropped')
  a.scope.build.name = 'My "Hill") os.exit() --'
  a.scope.builderName()
  const sent = String(a.commands[a.commands.length - 1])
  assert.ok(sent.includes('builderName("My Hill) os.exit() --")'), 'the name goes as one string: ' + sent)
  a.scope.builderWidth({ index: 1, width: 12 }, 2)
  assert.ok(String(a.commands[a.commands.length - 1]).includes('builderWidth(1, 14)'), 'wider')
  n = a.commands.length
  a.scope.builderDelete('1); os.exit(')
  assert.equal(a.commands.length, n, 'only gate numbers')
  // On the screen while driving, outside the panel: the builder's main buttons, like the race clock.
  const bar = html.slice(html.indexOf('ef-builder-bar'), html.indexOf('ng-if="data.trials.run && data.trials.inCar && raceFx.show"'))
  for (const part of ["builderDo(data.trials.builder.picked ? 'builderMoveHere' : 'builderDrop')", "builderDo('builderUndo')", "builderDo('builderTest')", "builderDo('builderSend')"])
    assert.ok(bar.includes(part), part + ' on the screen while building')
  // Send straight after a test run, next to Back to building.
  const testRow = html.slice(html.indexOf('Test run: race it like a real run.'), html.indexOf('Test run: race it like a real run.') + 900)
  assert.ok(testRow.includes("builderDo('builderSend')"), 'Send on the test run row')
})
const settle = async () => { for (let i = 0; i < 3; i++) await new Promise(r => setImmediate(r)) }
test('Help page: help.txt is read into sections, and every small ? opens a section that exists', async () => {
  const a = helpApp()
  const sections = a.scope.readHelp(help)
  const ids = sections.map(s => s.id)
  for (const id of ['start', 'jobs', 'fuel', 'robbers', 'mayday', 'base']) assert.ok(ids.includes(id), id + ' section')
  assert.equal(new Set(ids).size, ids.length, 'no two sections share an id')
  assert.ok(sections.every(s => s.title && s.lines.length), 'every section has a title and points')
  assert.ok(sections.every(s => s.lines.every(l => !l.startsWith('//'))), 'notes are not shown')
  assert.deepEqual([...sections.filter(s => s.online).map(s => s.id)], ['mayday', 'online', 'halloffame', 'watchlive', 'trialprizes', 'trackmaker', 'builder', 'trialadmin'], 'online-only sections are marked')
  const used = [...html.matchAll(/help\('(\w+)'\)/g)].map(m => m[1])
  assert.ok(used.length >= 10, 'small ? buttons across the HUD')
  for (const id of used) assert.ok(ids.includes(id), "help('" + id + "') has a section")
  assert.deepEqual(JSON.parse(JSON.stringify(a.scope.readHelp('# a | A\none\n// note\n\n# bad\ntwo\n# b | B | online\nthree'))),
    [{ id: 'a', title: 'A', online: false, lines: ['one', 'two'] }, { id: 'b', title: 'B', online: true, lines: ['three'] }])
})
test('Help page: the start page steps are its Getting started points, with the built-in copy matching help.txt', async () => {
  const a = helpApp()
  const fallback = a.scope.introSteps.slice()
  a.scope.help('start')
  await settle()
  const start = a.scope.readHelp(help).find(s => s.id === 'start')
  assert.deepEqual([...a.scope.introSteps], [...start.lines], 'the start page reads help.txt')
  assert.deepEqual([...fallback], [...start.lines], 'the copy used when help.txt cannot be read is the same')
  assert.ok(html.includes(`ng-click="help('start')"`) && html.includes('Read the full guide'), 'the start page links to the full guide')
})
test('Help page: {names} are filled in with the game\'s own numbers', () => {
  const a = helpApp()
  a.state({ state: 'READY', rules: { robberTake: '$1,000', empRange: 15 } })
  assert.equal(a.scope.helpLine('Take {robberTake} within {empRange} m'), 'Take $1,000 within 15 m')
  assert.equal(a.scope.helpLine('Unknown {nope}'), 'Unknown ...')
  const names = new Set([...help.split('\n').filter(l => !l.startsWith('//')).join('\n').matchAll(/\{(\w+)\}/g)].map(m => m[1]))
  const core = readFileSync(new URL('../mod/earth_freight/lua/ge/extensions/earthFreight/core.lua', import.meta.url), 'utf8')
  const runs = readFileSync(new URL('../mod/earth_freight/lua/ge/extensions/earthFreight/trialRuns.lua', import.meta.url), 'utf8')
  // Time Trials' names come from trialRules, which rulesView merges in.
  assert.ok(core.includes('self:trialRules()'), 'rulesView adds the Time Trials names')
  const rules = core.slice(core.indexOf('function c:rulesView()'), core.indexOf('function c:serverSaveWarning()')) +
    runs.slice(runs.indexOf('function c:trialRules()'), runs.indexOf('function c:trialsView('))
  for (const name of names) assert.match(rules, new RegExp('\\b' + name + ' = '), name + ' is sent by the game')
})
test('Help page: opens from ?, its ? glows until the first time, and closes with X or a click outside, not Esc', async () => {
  const store = {}
  const storage = { getItem: k => store[k] ?? null, setItem: (k, v) => { store[k] = String(v) } }
  const a = helpApp(storage)
  assert.equal(a.scope.helpState.seen, false, 'glows on a new game')
  assert.ok(html.includes(`ng-class="{'ef-help-new': !helpState.seen}"`), 'the glow is on the ? at the top of the HUD')
  a.scope.help()
  await settle()
  assert.equal(a.scope.helpOpen(), true)
  assert.equal(a.scope.helpState.at, 'start', 'the ? at the top opens Getting started')
  assert.equal(store['earthFreight.helpSeen'], '1', 'remembered')
  a.scope.help('robbers'); assert.equal(a.scope.helpState.at, 'robbers')
  a.scope.helpNext(); assert.equal(a.scope.helpState.at, 'mayday')
  a.scope.help('not-a-section'); assert.equal(a.scope.helpState.at, 'start', 'an unknown section opens the first one')
  const inside = {}, outside = {}
  a.scope.helpBackdrop({ target: inside, currentTarget: outside }); assert.equal(a.scope.helpOpen(), true, 'a click in the window keeps it')
  a.scope.helpBackdrop({ target: outside, currentTarget: outside }); assert.equal(a.scope.helpOpen(), false, 'a click outside closes it')
  a.scope.help('jobs'); a.scope.closeHelp(); assert.equal(a.scope.helpOpen(), false, 'X closes it')
  assert.ok(!/keydown|Escape|keyCode/.test(source), 'Esc is left to the game')
  const b = helpApp(storage)
  assert.equal(b.scope.helpState.seen, true, 'no glow after the first time, after a restart too')
})
test('Help page: the live page and the Discord are copied or opened, and only those two addresses', () => {
  const a = helpApp()
  a.scope.copyHelpLink('server')
  assert.equal(a.commands.at(-1), 'setClipboard("https://madmerick01.github.io/BeamNG-Worldwide-Trucking-Career-Dangerous-Contracts/")')
  assert.equal(a.scope.helpState.copied, 'server')
  a.scope.copyHelpLink('discord')
  assert.equal(a.commands.at(-1), 'setClipboard("https://discord.gg/eYJCfXNGbP")')
  a.scope.openHelpLink('discord')
  assert.match(a.commands.at(-1), /openWebBrowser\("https:\/\/discord\.gg\/eYJCfXNGbP"\)/)
  const count = a.commands.length
  a.scope.copyHelpLink('elsewhere'); assert.equal(a.commands.length, count, 'nothing else')
  const page = html.slice(html.indexOf('class="ef-help"'), html.indexOf('<div ng-if="!hud.minimised && !intro.open">'))
  for (const part of ["copyHelpLink('server')", "openHelpLink('server')", "copyHelpLink('discord')", "openHelpLink('discord')", 'closeHelp()', 'helpBackdrop($event)', 'Online only'])
    assert.ok(page.includes(part), part)
})
test('Help page: cannot be read, says so and tries again next time', async () => {
  let ok = false
  const a = app(null, null, { fetch: () => Promise.resolve(ok ? { ok: true, text: () => Promise.resolve(help) } : { ok: false }), Promise })
  a.scope.help('fuel'); await settle()
  assert.equal(a.scope.helpState.status, 'failed')
  assert.ok(a.scope.introSteps.length === 7, 'the start page keeps its steps')
  ok = true; a.scope.help('fuel'); await settle()
  assert.equal(a.scope.helpState.status, 'ready'); assert.equal(a.scope.helpState.at, 'fuel')
})
test('Fuel runs sit on the Town tab, not the Route tab', () => {
  const route = routePanes
  assert.ok(!route.includes('data.fuelRuns'), 'not on Route')
  for (const part of ['ng-click="teleportToDepot()"', 'ng-click="gpsToDepot()"', 'ng-click="gpsToRun(r)"']) assert.ok(townList.includes(part), part + ' on Town')
  assert.ok(!townList.includes('takeFuelRun('), 'loaded on the jobs board, not from the list')
})

test('the jobs board is on the desk\'s Town page, and opens there by itself once each time the player stops at a pickup point', () => {
  assert.ok(townPane.includes('class="ef-jobsboard"'), 'on the Jobs page, in its town pane')
  assert.ok(html.includes('<div ng-if="boardButton(data)" class="ef-jobsboard"'), 'only at a pickup point or depot, with nothing in the way')
  for (const part of ['ng-click="takeJob(j)"', 'ng-click="takeFuelRun(r)"', 'type="range"', 'ng-click="gpsJob(j, $event)"',
    'ng-click="gpsToRun(r)"', 'data.town.takeProblem', 'data.fuelRuns.problem', "help('depot')"]) {
    assert.ok(jobsBoard.includes(part), part + ' on the jobs board')
  }
  assert.ok(!html.includes('Open jobs board') && !html.includes('closeBoard()'), 'no separate button or window')
  assert.ok(html.includes('ng-click="openBoard()"'), 'the dash\'s pickup line opens it again')
  const a = app()
  const town = { id: 'gn1', name: 'Penrith', jobs: [{ id: 'food_gn1', allowed: true }], pickup: { inZone: false, distanceMetres: 120 } }
  a.state({ state: 'READY', arrived: true, town, stopped: true })
  assert.equal(a.scope.boardButton(a.scope.data), false, 'not away from the pickup point')
  a.scope.openBoard(); assert.equal(a.scope.desk.open, false, 'and it does not open')
  const at = { ...town, pickup: { inZone: true, distanceMetres: 10 } }
  a.state({ state: 'READY', arrived: true, town: at, stopped: false })
  assert.equal(a.scope.boardButton(a.scope.data), true, 'at the pickup point')
  assert.equal(a.scope.desk.open, false, 'not while still rolling')
  a.state({ state: 'READY', arrived: true, town: at, stopped: true })
  assert.equal(a.scope.desk.open, true, 'stopped: the desk opens')
  assert.equal(a.scope.tab, 'town', 'on the Town page')
  assert.equal(a.scope.boardName(a.scope.data), 'Penrith')
  a.scope.closeDesk()
  a.state({ state: 'READY', arrived: true, town: at, stopped: true })
  assert.equal(a.scope.desk.open, false, 'closed, it stays closed for this stop')
  a.scope.openBoard(); assert.equal(a.scope.desk.open, true, 'the dash line opens it again')
  a.state({ state: 'READY', arrived: true, town: at, stopped: true, load: { to: 'Blaxland' } })
  assert.equal(a.scope.desk.open, false, 'taking a job closes the desk')
  assert.equal(a.scope.boardButton(a.scope.data), false, 'and no board while on a job')
  a.state({ state: 'READY', arrived: true, town, stopped: false })
  a.state({ state: 'READY', arrived: true, town: at, stopped: true })
  assert.equal(a.scope.desk.open, true, 'driving off and back: it opens again')
  a.scope.closeDesk()
  a.state({ state: 'READY', arrived: true, town: at, partsChange: {} })
  assert.equal(a.scope.boardButton(a.scope.data), false, 'not over a bill')
  a.state({ state: 'READY', arrived: true, town: at, stranded: { distanceMetres: 900 } })
  assert.equal(a.scope.boardButton(a.scope.data), false, 'or while stranded')
  a.state({ state: 'READY', arrived: true, town: at, insurance: { fee: 1000, allowed: true } })
  assert.equal(a.scope.boardButton(a.scope.data), true, 'but an insurance offer after a crash leaves it: jobs can still be taken')
  const inZone = townList.slice(townList.indexOf('ng-if="data.town.pickup.inZone"'))
  assert.ok(inZone.slice(0, 700).includes('data.town.takeProblem'), 'the Town list says why no board when it is hidden')
  // A fuel depot: its runs on the same board, with the same button.
  const fuelRuns = { hub: { id: 'gn2', name: 'Orange' }, depot: { name: 'Caltex Terminal' }, atDepot: true, runs: [{ id: 'fuel_gn2_1', allowed: true }] }
  a.state({ state: 'READY', arrived: true, town, fuelRuns })
  assert.equal(a.scope.boardButton(a.scope.data), true, 'at the fuel terminal')
  assert.equal(a.scope.boardTown(a.scope.data), false, 'just the fuel runs')
  assert.equal(a.scope.boardName(a.scope.data), 'Caltex Terminal, Orange')
  a.state({ state: 'READY', arrived: true, town, fuelRuns: { ...fuelRuns, atDepot: false } })
  assert.equal(a.scope.boardButton(a.scope.data), false, 'not away from it')
  const b0 = app()
  b0.state({ state: 'READY', arrived: true, fuelRuns })
  assert.deepEqual([...b0.scope.pageTabs('jobs').map(t => t.id)], ['town', 'route'], 'a depot with no town still gets the Town page for its board')
  // The big button and pop-ups are moved onto the page body like the help page, and taken off again when the HUD goes.
  const holder = { querySelector: sel => (sel === '.ef-board' ? { tag: 'board', parentNode: null } : null) }
  const b = app(undefined, [holder])
  assert.ok(b.document.body.children.some(c => c.tag === 'board'), 'on the page body')
  b.handlers.$destroy()
  assert.ok(!b.document.body.children.some(c => c.tag === 'board'), 'removed with the HUD')
})

test('Pickup point: the Town tab points to it with a needle and a GPS button, and the minimised strip shows how far', () => {
  assert.match(html, /ng-style="arrowStyle\(data\.town\.pickup\)"/)
  assert.match(html, /ng-click="gpsToPickup\(\)"/)
  assert.match(html, /pickupStrip\(data\)/)
  assert.ok(!html.includes('useComputer'), 'no depot computer')
  const a = app()
  const pickup = { name: 'Penrith', distanceMetres: 180, direction: 'north-east', letters: 'NE', arrow: 45, radiusMetres: 50, gpsAllowed: false }
  a.state({ state: 'READY', town: { id: 'gn1', jobs: [], pickup } })
  assert.equal(a.scope.pickupStrip(a.scope.data).letters, 'NE', 'the strip shows the pickup point')
  assert.equal(a.scope.arrowStyle(pickup).transform, 'rotate(45deg)', 'the needle turns')
  let count = a.commands.length
  a.scope.gpsToPickup()
  assert.equal(a.commands.length, count, 'no GPS unless Lua allows it')
  a.state({ state: 'READY', town: { id: 'gn1', jobs: [], pickup: { ...pickup, gpsAllowed: true } } })
  a.scope.gpsToPickup()
  assert.equal(a.commands.at(-1), fixed('gpsToPickup()'))
  a.state({ state: 'READY', town: { id: 'gn1', jobs: [], pickup: { ...pickup, inZone: true } } })
  assert.equal(a.scope.pickupStrip(a.scope.data), null, 'not once you are there')
  a.state({ state: 'READY', town: { id: 'gn1', jobs: [], pickup }, load: { to: 'Blaxland' } })
  assert.equal(a.scope.pickupStrip(a.scope.data), null, 'not while on a job')
})

test('Drop-off point: close to it, the job card and the strip count the exact metres down, with a needle', () => {
  assert.ok(html.includes('ng-style="arrowStyle(dashArrow(data))"'), 'the needle on the dash')
  const a = app()
  a.state({ state: 'READY', load: { to: 'St Clair', pay: 900, distanceMetres: 4000, direction: 'north', point: { near: false, distanceMetres: 3000 } } })
  assert.equal(a.scope.trip(a.scope.data).metres, 4000, 'far off: the road estimate')
  a.state({ state: 'READY', load: { to: 'St Clair', pay: 900, distanceMetres: 400, direction: 'north', point: { near: true, distanceMetres: 310, arrow: 10 } } })
  assert.equal(a.scope.trip(a.scope.data).metres, 310, 'close: straight to the point')
  assert.equal(a.scope.dashArrow(a.scope.data).arrow, 10, 'and the needle points at it')
})

test('Relocate: the big map opens only when allowed, and the pop-up pays or goes back only when Lua allows it', () => {
  const a = readyApp()
  let count = a.commands.length
  a.state({ state: 'READY', shipping: { mapAllowed: false } }); a.scope.openBigMap()
  assert.equal(a.commands.length, count, 'no map while relocating is barred')
  a.state({ state: 'READY', shipping: { mapAllowed: true } }); a.scope.openBigMap()
  assert.match(a.commands.at(-1), /freeroam_bigMapMode/, 'the big map opens')
  count = a.commands.length
  a.state({ state: 'READY', relocateHere: { payAllowed: false, backAllowed: false } }); a.scope.payRelocation(); a.scope.goBackUnpaid()
  assert.equal(a.commands.length, count, 'refused while landing or going back')
  a.state({ state: 'READY', relocateHere: { payAllowed: true, backAllowed: true } })
  a.scope.payRelocation(); assert.equal(a.commands.at(-1), fixed('payRelocation()'))
  a.scope.goBackUnpaid(); assert.equal(a.commands.at(-1), fixed('goBackUnpaid()'))
  const relocate = html.slice(html.indexOf(`ng-if="tab === 'relocate'"`), html.indexOf(`ng-if="tab === 'home'"`))
  assert.ok(!relocate.includes('data.shipping.destinations') && !relocate.includes('searchShipping'), 'no list of places, no search')
  assert.ok(html.includes('ng-if="data.relocateHere"') && html.includes('ng-click="payRelocation()"') && html.includes('ng-click="goBackUnpaid()"'), 'the pop-up')
})
test('Relocate backup: pasted coordinates teleport or copy, and the on-foot pop-up only calls Lua when allowed', () => {
  const a = app()
  a.state({ state: 'READY', shipping: { mapAllowed: true } })
  a.scope.ship.coords = 'nonsense'; let count = a.commands.length
  a.scope.relocateTo(); a.scope.copyPasted()
  assert.equal(a.commands.length, count, 'nothing sent for text that is not coordinates'); assert.ok(a.scope.ship.error)
  a.scope.ship.coords = '-16.19, -67.73'
  a.scope.relocateTo(); assert.equal(a.commands.at(-1), fixed('relocateTo(-16.19, -67.73)'))
  a.scope.copyPasted(); assert.match(a.commands.at(-1), /setClipboard\("-16\.19000000, -67\.73000000"\)/)
  a.state({ state: 'READY', shipping: { mapAllowed: false } }); count = a.commands.length
  a.scope.relocateTo(); assert.equal(a.commands.length, count, 'not while relocating is barred')
  a.state({ state: 'READY', footAway: { backAllowed: false } }); a.scope.goBackToCar()
  assert.equal(a.commands.length, count, 'not while already going back')
  a.state({ state: 'READY', footAway: { backAllowed: true } }); a.scope.goBackToCar()
  assert.equal(a.commands.at(-1), fixed('goBackToCar()'))
  assert.ok(html.includes('ng-if="data.footAway && !data.relocateHere"') && html.includes('copyCoordinates(data.footAway)'), 'the on-foot pop-up with Copy')
  assert.ok(html.includes('copyCoordinates(data.relocateHere)'), 'the pay pop-up shows where you left, with Copy')
})

test('Stuck? on the dash: Recover rig and the tow under the dash, and the tow card stays up on foot', () => {
  const a = app()
  a.state({ state: 'READY', arrived: true })
  assert.equal(a.scope.stuckButton(), false, 'nothing to offer: no button')
  const tow = { range: 50, getOutAllowed: true, allowed: false }
  a.state({ state: 'READY', arrived: true, recover: {}, tow })
  assert.equal(a.scope.stuckButton(), true)
  assert.equal(a.scope.stuckCard(), false, 'closed until pressed')
  a.scope.toggleStuck(); assert.equal(a.scope.stuckCard(), true, 'Stuck? opens it')
  a.scope.toggleStuck(); assert.equal(a.scope.stuckCard(), false, 'and closes it')
  a.state({ state: 'READY', arrived: true, recover: {}, tow: { ...tow, onFoot: true, distance: 32, allowed: true } })
  assert.equal(a.scope.stuckCard(), true, 'on foot it shows by itself')
  let count = a.commands.length
  a.scope.towHere(); assert.equal(a.commands.length, count + 1, 'Tow car here works from the card')
  for (const part of ['ng-if="stuckCard(data)"', 'recoverRig()', 'getOut()', 'towHere()', 'data.tow.distance', 'Confirm tow']) assert.ok(corner.includes(part), part + ' under the dash')
  assert.ok(html.slice(html.indexOf('class="ef-dash"'), html.indexOf('class="ef-corner"')).includes('ng-click="toggleStuck()"'), 'the button on the dash')
})

test('the heli card under the dash has Back to my car', () => {
  const heli = corner.slice(corner.indexOf('ng-if="data.heli.hired"'))
  assert.ok(heli.slice(0, 900).includes('ng-click="backToCar()"') && heli.slice(0, 900).includes('Confirm: back to my car'))
})

test('the dash line also tells of a loose trailer, low fuel, a tow fee, insurance debt and corp requests', () => {
  const a = app()
  const line = d => { a.state({ state: 'READY', arrived: true, ...d }); const n = a.scope.dashAlert(); return n && [n.title, n.tab] }
  assert.deepEqual(line({ trailer: { owned: { out: true, hitched: false, loaded: true } } }), ['Trailer not hitched.', 'garage'])
  assert.equal(line({ trailer: { owned: { out: true, hitched: false, loaded: false } } }), null, 'an empty one left behind is fine')
  assert.deepEqual(line({ trailer: { owned: { returning: true } } }), ['Trailer coming back.', 'garage'])
  assert.deepEqual(line({ fuel: { litres: 5, capacity: 60 } }), ['Low fuel.', 'garage'])
  assert.equal(line({ fuel: { litres: 30, capacity: 60 } }), null)
  assert.deepEqual(line({ tow: { owed: 250 } }), ['Tow fee owed:', 'garage'])
  assert.deepEqual(line({ insuranceDebt: { owed: 9000 } }), ['Insurance debt:', 'garage'])
  assert.deepEqual(line({ home: { owned: { corp: { requests: [{ id: 1 }, { id: 2 }] } } } }), ['2 truckers', 'home'])
  assert.equal(a.scope.tabAlert('home'), true, 'and the Base page gets a dot')
  a.state({ state: 'READY', arrived: true, tow: { owed: 250 } })
  assert.equal(a.scope.tabAlert('garage'), true, 'a tow fee marks the Garage page')
})
test('Ghost: Off, My best or Week\'s best, only between runs, and the gap says who it is to', () => {
  const a = app()
  const at = (run) => a.state({ state: 'READY', arrived: true, trials: { inCar: true, tracks: [], run: { total: 5, next: 1, ...run } } })
  at({ state: 'approach', ghost: { choice: 'mine', changeAllowed: true, mine: true, mineTime: 61.5 } })
  const n = a.commands.length
  a.scope.trialGhost('week'); a.scope.trialGhost('os.exit')
  assert.equal(a.commands.length, n + 1, 'one of the three, nothing else')
  assert.ok(String(a.commands.at(-1)).includes('trialGhost("week")'), 'Week\'s best')
  assert.match(a.scope.ghostNote(a.scope.data.trials.run.ghost), /Your best, 1:01\.500/)
  at({ state: 'running', ghost: { choice: 'week', changeAllowed: false, week: true, racing: 'week', name: 'Ann', weekName: 'Ann', weekTime: 60 } })
  a.scope.trialGhost('off')
  assert.equal(a.commands.length, n + 1, 'not during a run')
  assert.equal(a.scope.vsLabel(a.scope.data.trials.run), 'VS ANN', 'the gap is to the leader')
  assert.equal(a.scope.vsLabel({ ghost: { racing: 'mine' } }), 'VS BEST')
  for (const where of ['ef-pits', 'data.trials.run.stopAllowed']) assert.ok(html.includes('ng-click="trialGhost(g.id)"'), where)
  assert.equal(html.split('ng-click="trialGhost(g.id)"').length - 1, 2, 'on the pit prep screen and the run card')
})


test('fuel-only depot keeps the Town jobs board after opening and after a HUD rebuild', () => {
  const a = app()
  const hub = { id: 'gn2', name: 'Regional hub' }
  const runs = [{ id: 'fuelrun_gn3', allowed: true }]
  const away = { state: 'READY', arrived: true, stopped: true, fuelRuns: { hub, runs, atDepot: false } }
  a.state(away)
  assert.deepEqual([...a.scope.pageTabs('jobs').map(t => t.id)], ['town', 'route'], 'depot preview is reachable outside towns')
  const at = { ...away, fuelRuns: { hub, runs, atDepot: true } }
  a.state(at)
  assert.equal(a.scope.desk.open, true)
  assert.equal(a.scope.tab, 'town', 'the fuel-only depot opens Town, even without a town payload')
  a.remount().state(at)
  assert.equal(a.scope.tab, 'town')
  a.scope.takeFuelRun(runs[0])
  assert.ok(a.commands.includes(fixed("takeFuelRun('fuelrun_gn3', 100)")))
})

test('an active freight load blocks the shared board and eligible foot access returns on completion', () => {
  const a = app()
  const town = { id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', name: 'Shared freight door', business: true,
    pickup: { inZone: true, door: true }, jobs: [{ id: 'parts_gn1', allowed: true }] }
  const foot = { state: 'READY', arrived: true, onFoot: true, stopped: false, town }
  a.state({ ...foot, load: { to: town.name, business: { id: town.id, inZone: true, delivery: { allowed: true } } } })
  assert.equal(a.scope.boardButton(a.scope.data), false)
  assert.equal(a.scope.bigAction(a.scope.data).kind, 'deliver', 'the native delivery action is available')
  a.state({ ...foot, town: { ...town, takeProblem: 'Park closer first.' } })
  assert.equal(a.scope.boardButton(a.scope.data), false)
  a.state(foot)
  assert.equal(a.scope.desk.open, true, 'walking to an eligible door uses the native Dispatch board')
  assert.equal(a.scope.boardName(foot), town.name)
})

test('the Town tab\'s filter row: distances show the map, Contracts shows fuel, power, VIP and teleport jobs', () => {
  const store = {}
  const storage = { getItem: k => (k in store ? store[k] : null), setItem: (k, v) => { store[k] = String(v) } }
  const a = app(storage)
  const town = { id: 'gn1', name: 'Penrith', pickup: { inZone: false }, jobs: [{ id: 'a' }, { id: 'b' }, { id: 'c', contract: { id: 'x' } }] }
  const fuelRuns = { hub: { name: 'Orange' }, runs: [{ id: 'f1' }] }
  const vip = { jobs: [{ id: 1 }, { id: 2, done: true }] }
  a.state({ state: 'READY', town, fuelRuns, vip })
  const s = a.scope
  assert.deepEqual(['all', 'freight', 'dangerous', 'vip', 'contracts'].map(k => s.kindCount(k, s.data)), [5, 2, 1, 1, 3])
  assert.equal(s.filtersShown(s.data), true)
  assert.equal(s.jobKind(s.data), 'map', 'the map first')
  assert.ok(s.mapMode() && s.showJob(town.jobs[0]) && !s.showJob(town.jobs[2]) && !s.showKind('fuel') && !s.showKind('vip'),
    'the map has the town jobs, not the contracts')
  s.setJobKind('contracts')
  assert.equal(store['earthFreight.jobKind'], 'contracts', 'kept for next time')
  assert.ok(!s.mapMode() && !s.showJob(town.jobs[0]) && s.showJob(town.jobs[2]) && s.showKind('fuel') && s.showKind('power') && s.showKind('vip'))
  s.pickDistance('long')
  assert.equal(s.jobKind(s.data), 'map', 'a distance goes back to the map')
  assert.equal(store['earthFreight.jobDistance'], 'long')
  const fit = s.mapFit()
  s.pickDistance('long')
  assert.equal(s.mapFit(), fit + 1, 'the same distance again fits the map again')
  s.setJobKind('contracts')
  a.state({ state: 'READY', town: { ...town, jobs: town.jobs.slice(0, 2) }, load: { to: 'Bathurst' }, fuelRuns, vip })
  assert.equal(s.jobKind(s.data), 'map', 'no contracts left: back to the map')
  a.state({ state: 'READY', fuelRuns, vip, nearbyRows: [] })
  assert.equal(s.jobKind(s.data), 'contracts', 'Contracts stays picked out of town')
  s.setJobKind('map')
  assert.equal(s.jobKind(s.data), 'map', 'out of town the page is Nearby, not the contracts')
  assert.equal(s.nearbyFirst(s.data), true, 'Nearby first, open and framed')
  assert.equal(s.nearbyMap(s.data), false, 'no places, no Nearby map')
  a.state({ state: 'READY', fuelRuns, vip, nearbyMe: { latitude: -33.7, longitude: 150.9 }, nearbyRows: [{ id: 'penrith', type: 'town', name: 'Penrith', latitude: -33.75, longitude: 150.69 }] })
  assert.equal(s.nearbyMap(s.data), true, 'out of town with no job, Nearby has a map')
  assert.ok(html.includes('<div ng-if="nearbyMap(data)" class="ef-jobsmap" earth-freight-jobs-map></div>'), 'its map')
  a.state({ state: 'READY', fuelRuns, vip, nearbyMe: { latitude: -33.7, longitude: 150.9 }, nearbyRows: [{ id: 'penrith', type: 'town', name: 'Penrith', latitude: -33.75, longitude: 150.69 }], load: { to: 'Bathurst' } })
  assert.equal(s.nearbyMap(s.data), false, 'on a job Nearby is a list: one map at a time')
  a.state({ state: 'READY', fuelRuns, vip, nearbyRows: [], load: { to: 'Bathurst' } })
  assert.equal(s.nearbyFirst(s.data), false, 'not with a job on board')
  assert.ok(html.includes("isOpen('nearby', nearbyFirst(data))"), 'Nearby opens by itself')
  s.setJobKind('contracts')
  s.setJobKind('nonsense'); assert.equal(store['earthFreight.jobKind'], 'contracts')
  assert.ok(html.includes('ng-click="pickDistance(o.id)"') && html.includes("ng-click=\"setJobKind('contracts')\""), 'the row')
  assert.ok(townList.includes('ng-if="listJob(j)"'), 'the list follows the filter')
  const townTab = townPane
  assert.ok(townTab.includes("YOU'RE AT THE PICKUP"), 'the VIP pickup card is on the Town tab too')
})

test('in a town with no job the Jobs page is only the filters, the map and the job card', () => {
  const a = app()
  const at = { latitude: 45.93, longitude: 6.76 }
  const town = { id: 'gn1', name: 'Penrith', pickup: { inZone: false }, jobs: [{ id: 'a', at, units: 2 }] }
  a.state({ state: 'READY', town, nearbyRows: [], recover: {} })
  const s = a.scope
  s.setTab('town')
  assert.equal(s.townQuiet(s.data), true)
  a.state({ state: 'READY', town, nearbyRows: [], recover: {}, load: { to: 'Bathurst' } })
  assert.equal(s.townQuiet(s.data), false, 'with a job on board the rest comes back')
  a.state({ state: 'READY', town })
  assert.equal(s.mapHasCard(s.data), false)
  s.toggleJob('a')
  assert.equal(s.mapHasCard(s.data), true, 'no GPS line under an open card')
  for (const part of ['data.nearbyRows && !townQuiet(data)', 'data.robMe && !townQuiet(data)']) assert.ok(html.includes(part), part)
  assert.equal((html.match(/ng-if="data\.gpsFeedback/g) || []).length, 2, 'one GPS line in each pane, not three')
  const garage = html.slice(html.indexOf(`<div ng-if="tab === 'garage'"`))
  const tools = garage.slice(garage.indexOf('class="ef-tools"'), garage.indexOf('class="ef-drawer"'))
  assert.ok(tools.includes(`ng-click="gTool('recover')"`), 'Recover rig on the tool board at the top of the Garage tab')
  assert.ok(garage.includes('ng-click="recoverRig()"'), 'its drawer recovers the rig')
  assert.equal((html.match(/ng-click="recoverRig\(\)"/g) || []).length, 2, 'on the dash and the Garage tab, not the Jobs page')
})

test('on the map a job shows only as a card once its pin is picked', () => {
  const a = app()
  const at = { latitude: 45.93, longitude: 6.76 }
  const town = { id: 'gn1', name: 'Penrith', pickup: { inZone: false }, jobs: [{ id: 'a', at, units: 2 }, { id: 'b', at, units: 2 }, { id: 'n', units: 2 }] }
  a.state({ state: 'READY', town })
  const s = a.scope
  assert.ok(!s.listJob(town.jobs[0]) && !s.listJob(town.jobs[1]), 'pinned jobs have no row')
  assert.ok(s.listJob(town.jobs[2]), 'a job with no place on the map keeps its row')
  assert.equal(s.mapHint(s.data), true, 'pick a pin')
  s.toggleJob('a')
  assert.ok(s.listJob(town.jobs[0]) && !s.listJob(town.jobs[1]), 'the picked job\'s card')
  assert.equal(s.mapHint(s.data), false)
  assert.equal((jobsBoard.match(/ng-if="!mapMode\(\) && blockedJobs/g) || []).length, 1, 'no folded list under the map')
})

test('at a pickup, fuel and power runs from elsewhere are on the jobs board with the town jobs', () => {
  for (const call of ['gpsToRun(r)', 'teleportToDepot()', 'gpsToPowerRun(r)', 'teleportToMine(s)', 'gpsToMine(s)']) {
    assert.ok(jobsBoard.includes('ng-click="' + call + '"'), call + ' on the jobs board')
  }
  assert.ok(jobsBoard.includes("data.fuelRuns && !data.load && !boardFuel(data) && showKind('fuel')"), 'fuel runs loaded elsewhere')
  assert.ok(jobsBoard.includes("data.powerRuns && !data.load && showKind('power') && otherPowerSources(data).length"), 'power runs loaded elsewhere')
  assert.ok(jobsBoard.includes('ng-repeat="s in otherPowerSources(data) track by s.id"'), 'every place but the one the board is at')
  assert.ok(townList.includes("data.fuelRuns && !data.load && !boardButton(data) && showKind('fuel')"), 'the separate fuel list only away from a jobs board')
  assert.ok(townList.includes("data.powerRuns && !data.load && !boardButton(data) && showKind('power')"), 'the separate power list only away from a jobs board')
})

test('the filter row counts an empty list from Lua (an empty object) as no jobs, not NaN', () => {
  const a = app()
  const town = { id: 'gn1', name: 'Penrith', pickup: { inZone: false }, jobs: [{ id: 'a' }, { id: 'c', contract: { id: 'x' } }] }
  a.state({ state: 'READY', town, fuelRuns: { runs: {} }, powerRuns: { earth: true, sources: {}, runs: {} }, vip: { jobs: {} } })
  const s = a.scope
  assert.equal(['all', 'freight', 'dangerous', 'vip', 'contracts'].map(k => s.kindCount(k, s.data)).join(','), '2,1,1,0,1')
})

test('Power runs: listed on the Town tab under Contracts, loaded on the jobs board at the source', () => {
  const a = app()
  const run = { id: 'power_osm_w1', source: 'coalmine', good: 'Coal', plant: 'Bayswater Power Station', to: 'Muswellbrook', pay: 90000, units: 60, allowed: false }
  const oil = { id: 'power_factory_osm_w2', source: 'factory', good: 'Plant supplies', plant: 'Tallawarra', to: 'Wollongong', pay: 50000, units: 0, allowed: false }
  const mine = { id: 'coalmine', good: 'Coal', name: 'Springvale Colliery', kind: 'Coal mine', at: false, runs: 1 }
  const refinery = { id: 'factory', good: 'Plant supplies', name: 'Clyde Works', kind: 'Factory', at: false, runs: 1 }
  const powerRuns = { earth: true, sources: [mine, refinery, { id: 'other', good: 'X' }], runs: [run, oil] }
  a.state({ state: 'READY', powerRuns })
  assert.equal(a.scope.kindCount('power'), 2, 'the power runs are counted')
  assert.equal(a.scope.kindCount('contracts'), 2, 'under Contracts')
  a.state({ state: 'READY', powerRuns, vip: { jobs: [{ id: 1 }] } })
  a.scope.setJobKind('contracts')
  assert.ok(a.scope.showKind('power') && a.scope.showKind('fuel') && a.scope.showKind('vip') && !a.scope.showKind('freight'), 'Contracts shows fuel, power and VIP runs')
  assert.equal(a.scope.powerSources(a.scope.data).length, 2, 'only sources with a place, or being looked for')
  assert.deepEqual(a.scope.sourceRuns(a.scope.data, refinery).map(r => r.id), [oil.id], 'each source lists its own runs')
  assert.equal(a.scope.boardPower(a.scope.data), false, 'no board away from a source')
  let count = a.commands.length
  a.scope.takePowerRun(run); a.scope.gpsToMine(mine); a.scope.teleportToMine(mine)
  assert.equal(a.commands.length, count, 'refused when Lua does not allow it')
  a.state({ state: 'READY', gpsAllowed: true, powerRuns: { ...powerRuns, sources: [{ ...mine, teleportAllowed: true }, refinery] } })
  a.scope.gpsToMine(mine); assert.equal(a.commands.at(-1), fixed("gpsToMine('coalmine')"))
  a.scope.gpsToPowerRun(run); assert.equal(a.commands.at(-1), fixed("gpsToPowerRun('power_osm_w1')"))
  a.scope.teleportToMine({ ...mine, teleportAllowed: true }); assert.equal(a.commands.at(-1), fixed("teleportToMine('coalmine')"))
  count = a.commands.length
  a.scope.teleportToMine({ ...mine, id: "x'); evil(", teleportAllowed: true })
  assert.equal(a.commands.length, count, 'only plain source ids')
  a.state({ state: 'READY', gpsAllowed: true, powerRuns: { ...powerRuns, atSource: 'coalmine', sources: [{ ...mine, at: true }, refinery], runs: [{ ...run, allowed: true }, oil] } })
  assert.equal(a.scope.boardPower(a.scope.data), true, 'the board opens at the mine')
  assert.equal(a.scope.boardName(a.scope.data), 'Springvale Colliery')
  assert.deepEqual(a.scope.boardPowerRuns(a.scope.data).map(r => r.id), [run.id], 'only the mine\'s runs on its board')
  a.scope.takePowerRun({ ...run, allowed: true })
  assert.equal(a.commands.at(-1), fixed("takePowerRun('power_osm_w1', 100)"))
  count = a.commands.length
  a.scope.takePowerRun({ ...run, id: "x'); evil(", allowed: true })
  assert.equal(a.commands.length, count, 'only plain ids')
  assert.ok(jobsBoard.includes('ng-click="takePowerRun(r)"'), 'Load is on the jobs board')
  assert.ok(!townList.includes('takePowerRun('), 'not in the list')
  for (const part of ['ng-click="teleportToMine(s)"', 'ng-click="gpsToMine(s)"', 'ng-click="gpsToPowerRun(r)"']) assert.ok(townList.includes(part), part + ' on Town')
})

test('Power runs: plant supplies load in town, so the HUD looks up only coal mines', () => {
  const a = app()
  const mine = { id: 'coalmine', good: 'Coal', name: 'Springvale', kind: 'Coal mine', at: false, runs: 1 }
  const town = { id: 'town', good: 'Plant supplies', name: 'Penrith', kind: 'Pickup point', town: true, at: true, runs: 1 }
  const runs = [{ id: 'power_osm_w1', source: 'coalmine' }, { id: 'power_town_osm_w9', source: 'town' }]
  a.state({ state: 'READY', powerRuns: { earth: true, atSource: 'town', sources: [mine, town], runs } })
  assert.equal(a.scope.boardPower(a.scope.data), true, 'the town pickup is a power board')
  a.scope.openBoard()
  assert.equal(a.scope.tab, 'town', 'a power-only board opens without a town or fuel payload')
  assert.ok(a.commands.includes(fixed("freightBoardOpened('town')")))

  assert.equal(a.scope.otherPowerSources(a.scope.data).map(s => s.id).join(','), 'coalmine', 'the board lists the mine below')
  a.state({ state: 'READY', powerRuns: { earth: true, sources: [mine, { ...town, at: false }], runs } })
  assert.equal(a.scope.otherPowerSources(a.scope.data).length, 2, 'away from a board, every place')
  for (const where of [jobsBoard, townList]) assert.ok(where.includes('ng-if="s.name && !s.at && !s.town" aria-label="Teleport to {{s.name}}"'), 'no Teleport within the town')
})

test('Power runs: nothing is looked up on the web for them, and a timed-out web answer is not taken as none', async () => {
  const asked = []
  let answer = { remark: 'runtime error: Query timed out in "query" at line 1 after 16 seconds.', elements: [] }
  const fetch = (u, o) => { asked.push(o.body); return Promise.resolve({ ok: true, json: () => Promise.resolve(answer) }) }
  const a = app(null, null, { fetch, Promise })
  a.state({ state: 'READY', powerRuns: { earth: true, lookups: [{ key: 's34e150:coalmine', latitude: -33.5, longitude: 150.5, good: 'coalmine' }], sources: [], runs: [] } })
  await new Promise(r => setTimeout(r, 10))
  assert.equal(asked.length, 0, 'no coal mine search')
  assert.equal(typeof a.scope.lookUpMine, 'undefined')
  a.scope.lookUpBusiness({ key: 'gn46:bricks', latitude: -33.8, longitude: 150.8, good: 'bricks', metres: 1500, widerMetres: 3000 })
  await new Promise(r => setTimeout(r, 10))
  assert.equal(asked.length, 1, 'a business search that timed out stops')
  assert.ok(!a.commands.some(c => c.includes('noBusiness')), 'and is not taken as no business')
})

test('physical Base uses a compact right placement toolbar and restores Dispatch', () => {
  const a = app()
  const layouts = [{ id: 'classic', name: 'Classic Compound' }, { id: 'truckstop', name: 'Truck Stop' }]
  const state = preview => ({ state: 'READY', home: { physical: { layouts, defaultLayout: 'classic', canStart: true, preview } } })
  a.state(state())
  a.scope.openDesk('base')
  a.scope.depotCommand('start')
  assert.equal(a.commands.at(-1), fixed("depotCommand('start:classic')"))
  a.state(state({ layout: 'classic', fixed: false }))
  assert.equal(a.scope.desk.open, false)
  a.scope.openDesk('garage')
  assert.equal(a.scope.desk.open, false)
  a.scope.selectDepotLayout('truckstop')
  assert.equal(a.commands.at(-1), fixed("depotCommand('layout:truckstop')"))
  a.scope.depotCommand('fix')
  assert.equal(a.commands.at(-1), fixed("depotCommand('fix')"))
  a.state(state({ layout: 'truckstop', fixed: true, canConfirm: false }))
  const calls = a.commands.length
  a.scope.depotCommand('confirm')
  assert.equal(a.commands.length, calls)
  a.state(state({ layout: 'truckstop', fixed: true, canConfirm: true }))
  a.scope.depotCommand('confirm')
  assert.equal(a.commands.at(-1), fixed("depotCommand('confirm')"))
  a.state(state())
  assert.equal(a.scope.desk.open, true)
  assert.equal(a.scope.tab, 'base')
  assert.match(html, /placement \{ position:fixed; right:14px/)
  a.state(state({aerial:true, fixed:true}))
  a.scope.moveSite('forward')
  assert.equal(a.commands.at(-1),fixed("depotCommand('forwardLarge')"))
  a.scope.depotTools.fine=true
  a.scope.moveSite('turnRight')
  assert.equal(a.commands.at(-1),fixed("depotCommand('turnRight')"))
  assert.equal(a.scope.stuckCard({...a.scope.data,tow:{onFoot:true}}),false)
  assert.notEqual(a.scope.depotTint({state:'pending'}),a.scope.depotTint({state:'valid',adjusted:true}))
  const panel = html.slice(html.indexOf('aria-label="Depot placement"'), html.indexOf('</section>'))
  assert.match(panel, /ng-click="depotCommand\('confirm'\)" ng-disabled="!data.home.physical.preview.canConfirm"/)
  assert.match(panel, /dragDepot/)
  assert.match(panel, /holdDepot/)
})

test('Garage keeps parked vehicle details, guidance and wrapping actions in separate rows', () => {
  const row = html.match(/ng-repeat="car in data.fleet.parked[\s\S]+?(?=ng-repeat="n in fleetEmpty)/)[0]
  assert.match(row, /ef-prow-main[\s\S]*fleet-name[\s\S]*\{\{car.name\}\}[\s\S]*fleet-guide[\s\S]*fleet-actions/)
  assert.match(html, /fleet-actions \{ display:flex; flex-wrap:wrap/)
  assert.match(html, /ng-click="guideDepotSwitch\(\)"/)
  assert.ok(!html.includes('ng-click="depotParkingAction()"'))
  const a = app()
  const car = { index: 1, driveAllowed: true }
  a.state({ state: 'READY', fleet: { guideBay: 'E-03', parkReady: false }, trailer: { deliveryAllowed: true } })
  a.scope.guideDepotSwitch()
  assert.equal(a.commands.at(-1), fixed('guideDepotSwitch()'))
  a.scope.parkDepotVehicle(car)
  assert.equal(a.commands.at(-1), fixed('guideDepotSwitch()'))
  a.scope.bringOutTrailer(true)
  assert.equal(a.commands.at(-1), fixed('bringOutTrailer(true)'))
})

test('business pickup guidance shows the real radius and yields to the arrived board', () => {
  const a = app()
  const compass = { name: 'Depot freight pickup', distanceMetres: 51, radiusMetres: 50, inZone: false }
  const town = { name: 'Depot freight pickup', business: true, jobs: [], pickup: { inZone: false } }
  a.state({ state: 'READY', freightCompass: compass, town })
  assert.equal(a.scope.short(a.scope.pickupStrip(a.scope.data).radiusMetres), '50 m')
  assert.match(html, /Stop within \{\{short\(pickupStrip\(data\).radiusMetres\)\}\}/)
  a.state({ state: 'READY', freightCompass: compass, town: { ...town, pickup: { inZone: true } } })
  assert.equal(a.scope.pickupStrip(a.scope.data), null)
  assert.equal(a.scope.boardButton(a.scope.data), true)
})

test('completed trailer storage uses the delivery toast centred on screen', () => {
  const a = app()
  const flash = { kind: 'trailer_stored', title: 'Trailer stored', text: 'FPU Long Fuel Tanker\nParking bay E-08' }
  const state = { state: 'READY', flash }
  a.state(state)
  assert.equal(a.scope.notice(state).text, flash.text)
  assert.match(html, /toast\.\S*trailer-stored \{ top:50%; transform:translate\(-50%, -50%\)/)
  assert.match(html, /data.flash.kind === 'trailer_stored'/)
})

test('interaction HUD preference survives rebuilding and preserves manual access', () => {
  const storage = {getItem(k) { return this[k] }, setItem(k,v) { this[k]=v }}
  const a=app(storage)
  assert.equal(a.scope.autoHud,true)
  a.scope.toggleAutoHud()
  const b=app(storage)
  const town={ id:'gn1', name:'Penrith', jobs:[{id:'food_gn1',allowed:true}], pickup:{inZone:true,distanceMetres:10} }
  for (const t of [town,null,town]) b.state({state:'READY',arrived:true,town:t,stopped:true})
  assert.equal(b.scope.desk.open,false)
  assert.equal(b.scope.boardButton(b.scope.data),true)
  b.scope.openBoard()
  assert.equal(b.scope.desk.open,true)
})


test('physical Base shows Lua prices and routes redevelopment and fuel commands', () => {
  assert.ok(html.includes('Change layout') && html.includes('Move depot'))
  assert.ok(html.includes('depotLayout().price | number:0') && html.includes('d.price | number:0'))
  assert.ok(html.includes('preview.downsizing') && html.includes('preview.redevelop'))
  assert.ok(!html.includes('Change Depot Layout'))
  const a=app()
  a.state({state:'READY',gpsAllowed:true,fuelRuns:{hub:{name:'Sydney'},teleportAllowed:true},
    home:{physical:{placed:20,layouts:[{id:'fleet'}],fuel:{revision:5}}}})
  a.scope.depotCommand('socket')
  assert.equal(a.commands.at(-1),fixed("depotCommand('socket')"))
  a.scope.redevelopDepot('fleet')
  assert.equal(a.commands.at(-1),fixed("depotCommand('replace:fleet')"))
  a.scope.data.home.physical.choice='fleet'
  a.scope.redevelopDepot('fleet',true)
  assert.equal(a.commands.at(-1),fixed("depotCommand('approve:fleet')"))
  a.scope.depotCommand('withdraw')
  assert.equal(a.commands.at(-1),fixed("depotCommand('withdraw')"))
  a.scope.gpsToDepot()
  assert.equal(a.commands.at(-1),fixed('gpsToDepot()'))
  a.scope.teleportToDepot()
  assert.equal(a.commands.at(-1),fixed('teleportToDepot()'))
  a.scope.facilityFuel('diesel')
  assert.equal(a.commands.at(-1),fixed("facilityFuel('diesel',5)"))
  const count=a.commands.length
  a.scope.facilityFuel('fill')
  a.scope.depotCommand('pump')
  a.scope.redevelopDepot('invented')
  assert.equal(a.commands.length,count)
  assert.ok(!html.includes("facilityFuel('fill')"))
})
test('depot uses independent BeamNG Custom units and one HUD preference', () => {
  const a = app()
  a.state({state:'READY',measurements:{distance:'mi',weight:'kg',volume:'gal',consumption:'MPG'}})
  assert.equal(a.scope.volume(3.785411784),'1 gal')
  assert.equal(a.scope.mass(17700),'17,700 kg')
  assert.equal(a.scope.consumption(10),'23.5 MPG')
  assert.equal(a.scope.short(10),'33 ft')
  a.state({state:'READY',measurements:{distance:'km',weight:'lb',volume:'L'}})
  assert.equal(a.scope.mass(100),'220.5 lb')
  assert.equal(a.scope.volume(200000),'200,000 L')
  assert.equal((html.match(/toggleAutoHud\(\)/g)||[]).length,1)
})

test('freight panel reports transitions and distinguishes explicit route searches', () => {
  const a = app()
  const town = { id: 'gn1', name: 'Penrith', jobs: [], pickup: { inZone: true } }
  a.scope.toggleAutoHud()
  a.state({ state: 'READY', arrived: true, town })
  a.commands.length = 0
  a.scope.openBoard()
  a.state({ state: 'READY', arrived: true, town })
  a.scope.setTab('route')
  a.scope.setJobDistance('long')
  a.scope.closeDesk()
  assert.deepEqual(a.commands.filter(c => /setFreightPanel|setJobDistance/.test(c)), [
    fixed("setFreightPanel('town')"), fixed("setJobDistance('long')"), fixed("setFreightPanel('')")
  ], 'in a town the Jobs page shows the board, so it stays the town panel')
  // Out of town the Jobs page has no board: the route panel, and the distance buttons search nearby.
  a.state({ state: 'READY', arrived: true })
  a.commands.length = 0
  a.scope.openDesk('route')
  a.scope.setJobDistance('short')
  assert.deepEqual(a.commands.filter(c => /setFreightPanel|setJobDistance/.test(c)), [
    fixed("setFreightPanel('route')"), fixed("setJobDistance('short', true)")
  ])
})

test('the dash\'s big button is the one thing to press next, and its news line does not repeat it', () => {
  const a = app()
  const town = { id: 'gn1', name: 'Penrith', jobs: [], pickup: { inZone: true } }
  assert.equal(a.scope.dashAction({ state: 'READY' }), null, 'nothing waiting: no button, Dispatch takes the row')
  a.state({ state: 'READY', arrived: true, stopped: true, town })
  assert.equal(a.scope.dashAction().label, 'Open jobs board', 'at a pickup: the jobs board')
  a.scope.runDashAction()
  assert.equal(a.scope.desk.open, true); assert.equal(a.scope.tab, 'town')
  a.state({ state: 'READY', town, partsChange: { cost: 3610 } })
  assert.equal(a.scope.dashAction().label, 'Parts bill \u00b7 $3,610: pay or undo', 'a bill comes before the board')
  assert.equal(a.scope.dashNews(), null, 'and the line under it does not say it again')
  a.scope.closeDesk(); a.scope.runDashAction()
  assert.equal(a.scope.desk.open, true); assert.equal(a.scope.tab, 'garage', 'it opens the Garage page')
  a.state({ state: 'READY', licence: { ready: true, canBuy: true, next: { name: 'Car', price: 1000 } } })
  assert.equal(a.scope.dashAction().label, 'Get Car licence \u00b7 $1,000')
  a.commands.length = 0; a.scope.runDashAction()
  assert.deepEqual(a.commands, [fixed('buyLicence()')], 'it buys the licence')
  a.state({ state: 'READY', town: { name: 'Servoz', delivery: { allowed: true, pay: 7300 } } })
  assert.equal(a.scope.dashAction().label, 'Deliver \u00b7 $7,300', 'at the drop-off: Deliver, first of all')
  assert.equal(a.scope.dashAction().color, 'green')
  const dash = html.slice(html.indexOf('class="ef-dash"'), html.indexOf('class="ef-corner"'))
  assert.ok(dash.indexOf('ng-click="runDashAction()"') < dash.indexOf('ng-click="openDesk()"'), 'the big button, then Dispatch')
  assert.ok(dash.includes('ng-click="toggleDashMenu()"') && dash.includes('ng-if="dashMenu.open" class="ef-dmenu"'), 'and the ⋯ menu')
  a.scope.toggleDashMenu(); assert.equal(a.scope.dashMenu.open, true); a.scope.toggleDashMenu(); assert.equal(a.scope.dashMenu.open, false)
})

test('the Jobs page shows your job, the board and nearby together, and folds jobs the rig can\'t carry', () => {
  const a = app()
  const jobs = [{ id: 'a', good: 'Bricks', to: 'Servoz', units: 3 }, { id: 'b', good: 'Water', to: 'Passy', units: 0, fluid: true }]
  a.state({ state: 'READY', arrived: true, town: { id: 'gn1', name: 'Penrith', jobs, pickup: { inZone: true } } })
  a.scope.openDesk('route')
  assert.equal(a.scope.jobsPane('route'), true); assert.equal(a.scope.jobsPane('town'), true, 'in a town both show, whichever tab')
  a.scope.openDesk('garage'); assert.equal(a.scope.jobsPane('route'), false, 'not on other pages')
  assert.equal(a.scope.showJob(jobs[0]), true); assert.equal(a.scope.showJob(jobs[1]), false, 'no tank: folded')
  assert.deepEqual({ ...a.scope.blockedJobs(a.scope.data, true) }, { count: 1, names: 'water to Passy' })
  a.scope.toggleBlocked(); assert.equal(a.scope.showJob(jobs[1]), true, 'opened: listed again')
  a.scope.toggleBlocked()
  assert.ok(html.indexOf('class="ef-myjob"') < townStart && townStart < html.indexOf("toggle('nearby')"), 'your job, then the board, then nearby')
  assert.ok(html.includes('ng-click="toggleBlocked()"'))
})

test('Deliver shows whenever Lua allows it, and greyed with the reason at the drop-off when it does not', () => {
  const a = app()
  // Online, the marker's circle can be smaller than the one delivery checks: Lua allows it, so the button is there.
  a.state({ state: 'READY', arrived: true, stopped: true,
    load: { pay: 900, to: 'Acme', business: { name: 'Acme', inZone: false, delivery: { allowed: true } } } })
  assert.equal(a.scope.bigAction().kind, 'deliver')
  assert.equal(a.scope.bigAction().allowed, true)
  assert.equal(a.scope.dashAction().label, 'Deliver \u00b7 $900', 'the dash offers Deliver too')
  // A town job at its drop-off point, held back by something: greyed out, with the reason under it.
  a.state({ state: 'READY', arrived: true, stopped: true, load: { pay: 500, to: 'Ely', point: { inZone: true } },
    town: { name: 'Ely', delivery: { pay: 500, allowed: false, problem: 'Settle your garage bill first.' } } })
  assert.equal(a.scope.bigAction().allowed, false)
  assert.equal(a.scope.bigAction().sub, 'Settle your garage bill first.')
  const n = a.commands.length
  a.scope.runBigAction()
  assert.equal(a.commands.length, n, 'a greyed Deliver sends nothing')
  // Still on the way into town: no button yet.
  a.state({ state: 'READY', arrived: true, stopped: true, load: { pay: 500, to: 'Ely', point: { inZone: false } },
    town: { name: 'Ely', delivery: { pay: 500, allowed: false, problem: 'Drive to the drop-off point.' } } })
  assert.equal(a.scope.bigAction(), null)
})

test('Base tiles separate browsing from purchases and driveway work', () => {
  const base = html.slice(html.indexOf('class="ef-garage ef-base"'), html.indexOf("tab === 'stickman_gps'", html.indexOf('class="ef-garage ef-base"')))
  const tiles = [...base.matchAll(/<button [^>]*class="ef-tile"[^>]*ng-click="([^"]+)"[^>]*>[\s\S]*?<b>([^<]+)<\/b>/g)]
  const actions = new Map(tiles.map(([, action, label]) => [label, action]))
  const state = { base: {} }
  for (const [label, panel] of Object.entries({
    'Buy base': 'buy', 'Build depot': 'build', 'Change layout': 'layout',
    Driveway: 'driveway', 'Fuel station': 'fuel', Corporation: 'corp', 'Join corporation': 'others'
  })) {
    const click = actions.get(label)
    assert.ok(click, label)
    vm.runInNewContext(click, state)
    assert.equal(state.base.panel, panel)
    vm.runInNewContext(click, state)
    assert.equal(state.base.panel, null)
  }
  assert.equal(actions.get('Move depot'), "depotCommand('relocate')")
  assert.equal(actions.get('Base map'), 'openBaseMap()')
  assert.ok(base.includes("isConfirming('home', data.home.price)"))
  assert.ok(base.includes('redevelopDepot(p.choice,true)'))
})

test('Used lot shows the next licence for unsold locked stock and keeps review separate from payment', () => {
  const a = app()
  const offer = { slot: 2, licence: { id: 'MR', over: true }, allowed: false }
  const licence = { id: 'LR', next: { id: 'MR', price: 1000 }, ready: true, canBuy: false }
  a.scope.data = { usedCars: { offers: [offer] }, licence }
  assert.equal(a.scope.usedLotUpgrade(), true)
  const before = a.commands.length
  a.scope.buyUsedCar(offer)
  a.scope.buyLicence()
  assert.equal(a.commands.length, before)
  a.scope.askToPay('usedLicence', 1000)
  a.scope.openUsedCars(false)
  assert.equal(a.scope.isConfirming('usedLicence', 1000), false)
  a.scope.openUsedCars(true)
  licence.canBuy = true
  a.scope.buyLicence()
  assert.match(a.commands.at(-1), /buyLicence\(\)/)
  offer.sold = true
  assert.equal(a.scope.usedLotUpgrade(), false)
  offer.sold = false
  offer.licence.over = false
  offer.allowed = true
  assert.equal(a.scope.usedLotUpgrade(), false)
  a.scope.buyUsedCar(offer)
  assert.match(a.commands.at(-1), /buyUsedCar\(2\)/)
  const lot = html.slice(html.indexOf('Second-Hand Motors'), html.indexOf('ng-if="data.carYard.trailerYard"'))
  for (const label of ['ef-yard-car', 'Review deal', 'Good deal', 'offer.km', 'offer.keepCost', 'offer.short', 'Confirm licence']) {
    assert.ok(lot.includes(label), label)
  }
})

test('World Tour sends only available travel actions', () => {
  const a = app()
  for (const action of ['start', 'board', 'resume']) {
    a.state({state: 'READY', tour: {action}})
    if (action === 'start') {
      a.scope.openDesk('tour')
      assert.equal(a.scope.tourOffer.seen, true)
      const count = a.commands.length
      a.scope.tourTravel()
      assert.equal(a.commands.length, count, 'no travel before confirmation')
      a.scope.tourOffer.confirm = true
      a.scope.closeDesk()
      assert.equal(a.scope.tourOffer.confirm, false)
      a.scope.openDesk('tour')
      a.scope.tourOffer.confirm = true
    }
    a.scope.tourTravel()
    assert.equal(a.commands.at(-1), fixed("tourTravel('" + action + "')"))
  }
  for (const tour of [{action: 'other'}, {action: 'board', problem: 'Cargo'}, {action: 'start', booking: true}]) {
    a.state({state: 'READY', tour})
    const count = a.commands.length
    a.scope.tourTravel()
    assert.equal(a.commands.length, count)
  }
})

test('Cab cues follow user clicks and confirmed results, independently of existing sounds', () => {
  const played = [], settings = new Map(), listeners = new Set()
  const doc = {
    addEventListener(type, listener) { if (type === 'click') listeners.add(listener) },
    removeEventListener(type, listener) { listeners.delete(listener) }
  }
  class Audio {
    constructor(src) { this.src = src }
    load() {}
    play() { played.push(this.src.split('/').pop()) }
  }
  const storage = { getItem: k => settings.get(k), setItem: (k, v) => settings.set(k, v) }
  const a = app(storage, [{ownerDocument: doc}], { Audio })
  const click = (cue, disabled = false) => listeners.forEach(fn => fn({target: {
    closest: () => ({disabled, hasAttribute: () => true, getAttribute: () => cue})
  }}))
  const sound = cue => a.handlers.EarthFreightCabSound({}, {cue})
  a.state({state: 'READY', cashSound: 2})
  a.scope.setTab('garage')
  click('open', true)
  sound('invalid')
  a.handlers.EarthFreightManualSave({}, {state: 'saving'})
  assert.deepEqual(played, [])
  click('tap'); click('tap')
  sound('manifest')
  a.handlers.EarthFreightManualSave({}, {state: 'saved'})
  assert.deepEqual(played, ['01-switch.wav', '07-manifest.wav', '10-saved.wav'])
  a.scope.toggleCabAudio()
  sound('receipt')
  a.state({state: 'READY', cashSound: 3})
  assert.deepEqual(played.slice(3), ['cha_ching.wav'])
  a.remount()
  assert.equal(listeners.size, 1)
  assert.equal(a.scope.cabAudio.on, false)
  a.handlers.$destroy()
  assert.equal(listeners.size, 0)
})

test('Cab sound files are packaged PCM and existing delivery and EMP controls stay untagged', () => {
  const assets = [...source.matchAll(/: '(\d\d-[a-z-]+)'/g)].map(m => m[1])
  assert.equal(assets.length, 15)
  for (const id of assets) {
    const wav = readFileSync(new URL('../mod/earth_freight/ui/modules/apps/TruckingCareerDC/cab/' + id + '.wav', import.meta.url))
    assert.equal(wav.toString('ascii', 0, 4), 'RIFF')
    assert.equal(wav.readUInt16LE(20), 1)
    assert.equal(wav.readUInt32LE(24), 44100)
  }
  assert.doesNotMatch(html, /ng-click="(?:deliverJob|empThief|buyParts|toggleMusic)\(\)" data-ef-cab/)
  assert.match(html, /ng-click="setPage\(p\)" data-ef-cab="tap"/)
})

test('Cab radio only sends fixed controls and shows confirmed playback', () => {
  const a = app()
  a.state({ state: 'READY', radio: {} })
  for (const action of ['enable', 'power', 'up', 'down', 'disable', 'follow', 'prev', 'next', 'scan', 'main', 'preset1', 'preset6', 'save1', 'save2', 'save3', 'recall1', 'recall2', 'recall3', 'clear1', 'clear2', 'clear3']) {
    a.scope.controlCabRadio(action)
    assert.equal(a.commands.at(-1), fixed("controlCabRadio('" + action + "')"))
  }
  const n = a.commands.length
  a.scope.controlCabRadio('unknown')
  a.scope.controlCabRadio('preset7')
  a.scope.controlCabRadio('save4')
  a.scope.controlCabRadio('clear0')
  assert.equal(a.commands.length, n)
  assert.equal(a.scope.cabStatus({connected: false}), 'Start TruckingRadio.exe')
  assert.equal(a.scope.cabStatus({connected: true, power: true, status: 'off'}), 'Tuning…')
  assert.equal(a.scope.cabStatus({connected: true, power: true, status: 'playing'}), 'On air')
  assert.equal(a.scope.cabStatus({connected: true, power: false, status: 'playing'}), 'Off')
})

test('Cab radio setup offers the fixed native download and enables the dash', () => {
  const a = app()
  a.state({ state: 'READY', radio: {} })
  a.scope.downloadRadio()
  assert.ok(a.commands.some(c => c.includes('/releases/latest/download/TruckingRadio.exe')))
  assert.equal(a.commands.at(-1), fixed("controlCabRadio('enable')"))
  assert.equal(a.scope.hud.radioLinkCopied, true)
})

test('Radio invitation is dismissible and stays hidden after cab setup', () => {
  const d = { state: 'READY', balance: 0, radio: {} }
  const a = app()
  a.state(d)
  assert.equal(a.scope.showRadioInvite(d), true)
  for (const radio of [null, { open: true }, { playing: 'Coast' }, { cab: { connected: false } }]) {
    assert.equal(a.scope.showRadioInvite({ ...d, radio }), false)
  }
  a.scope.dismissRadioInvite()
  assert.equal(a.scope.showRadioInvite(d), false)
  const b = app()
  b.state({ ...d, radio: { cab: { connected: true } } })
  b.state(d)
  assert.equal(b.scope.showRadioInvite(d), false)
})

test('loot drop card: Fit only for a part that can go on, the ✕ ends the drop or closes its note, GPS goes to it', () => {
  const a = app()
  a.state({ state: 'READY', mode: 'play', loot: { at: { latitude: 1, longitude: 2 }, arrived: true,
    parts: [{ n: 1, name: 'Carbon door' }, { n: 2, name: 'Race intake', problem: 'Wait a moment.' }, { n: 3, fitted: true }] } })
  a.commands.length = 0
  a.scope.lootFit(a.scope.data.loot.parts[0]); a.scope.lootFit(a.scope.data.loot.parts[1]); a.scope.lootFit(a.scope.data.loot.parts[2])
  a.scope.lootGps(); a.scope.closeLoot()
  assert.deepEqual(a.commands.map(c => c.match(/earthFreight_core\.(\w+\([^)]*\))/)[1]), ['lootFit(1)', 'lootGps()', 'closeLoot()'])
  a.state({ state: 'READY', mode: 'play', loot: { gone: true, note: 'The locals gave up waiting at the loot drop.' } })
  a.commands.length = 0
  a.scope.closeLoot()
  assert.match(a.commands[0], /dismissLootNote\(\)/)
  assert.match(html, /ng-repeat="p in data\.loot\.parts track by p\.n"/)
  assert.match(html, /data\.loot\.folded/)
  a.commands.length = 0
  a.scope.toggleLoot()
  assert.equal(a.commands.length, 0)
  a.state({state:'READY', loot:{ folded:true, title:'Fleet renewal' }})
  a.scope.toggleLoot()
  assert.equal(a.commands.at(-1), fixed('toggleLoot()'))
})

test('the dash shows the flight mode in the Waler and the Jahash, and how to change it', () => {
  const a = app()
  a.state({ state: 'READY' })
  assert.equal(a.scope.flightMode.name, '', 'nothing in a car')
  const tell = (craft, mode) => a.handlers.EarthFreightFlightMode({}, { craft, mode })
  tell('Rocket', 'steady')
  assert.equal(JSON.stringify(a.scope.flightMode), JSON.stringify({ craft: 'Rocket', name: 'Assisted', keys: 'Press N to fly by hand', height: '', way: '', guide: null, saved: false }))
  a.handlers.EarthFreightFlightMode({}, { craft: 'Rocket', mode: 'steady', height: '388 km', way: 'climbing 540 km/h' })
  assert.equal(a.scope.flightMode.height + ', ' + a.scope.flightMode.way, '388 km, climbing 540 km/h', 'how high the rocket is')
  a.handlers.EarthFreightFlightMode({}, { craft: 'Rocket', mode: 'hands', guide: { state: 'soon', todo: 'Brake in 4 s', most: 'up to 300 km/h is safe here' } })
  assert.equal(a.scope.flightMode.guide.todo, 'Brake in 4 s', 'the landing guide')
  a.handlers.EarthFreightFlightMode({}, { craft: 'Rocket', mode: 'steady', saved: true })
  assert.ok(a.scope.flightMode.saved && !a.scope.flightMode.guide, 'Assisted took over')
  tell('Jahash', 'assisted')
  assert.equal(JSON.stringify(a.scope.flightMode), JSON.stringify({ craft: 'Jahash', name: 'Assisted', keys: 'Press N for Simulation, Shift+N for Realistic', height: '', way: '', guide: null, saved: false }))
  tell('Jahash', 'simulation')
  assert.equal(a.scope.flightMode.name, 'Simulation')
  tell('Jahash', 'nonsense')
  assert.equal(a.scope.flightMode.name, 'Simulation')
  a.advance(60000)
  assert.equal(a.scope.flightMode.name, 'Simulation', 'it stays, as when the game is paused')
  a.handlers.VehicleFocusChanged({}, {})
  tell('Jahash', 'simulation')
  assert.equal(a.scope.flightMode.name, '', 'it goes with the aircraft, whatever it says last')
  a.advance(500)
  tell('Waler', 'realistic')
  assert.equal(a.scope.flightMode.craft + a.scope.flightMode.name, 'WalerRealistic')
  const dash = html.slice(html.indexOf('class="ef-dash"'), html.indexOf('class="ef-corner"'))
  assert.match(dash, /ng-if="flightMode\.name" class="ef-flight"/)
  assert.match(dash, /flightMode\.height" class="ef-height"/)
})

test('the Condition and Fuel boxes open repairs and refuelling, and the Fuel box lights up at a pump', () => {
  const garage = html.slice(html.indexOf(`<div ng-if="tab === 'garage'"`))
  const tools = garage.slice(garage.indexOf('class="ef-tools"'), garage.indexOf('class="ef-drawer"'))
  assert.ok(!tools.includes("gTool('repair')") && !tools.includes('refuel()'), 'no separate Repair or Refuel buttons')
  assert.ok(garage.includes('Condition and repairs'), 'the Condition box says it holds repairs')
  const fuel = garage.slice(garage.indexOf("data.refuel && gToolOpen('fuel')"), garage.indexOf("data.recover && gToolOpen('recover')"))
  assert.ok(fuel.includes('ng-click="refuel()"'), 'the Fuel panel has its own Refuel now button')
  const a = readyApp()
  a.state({ state: 'READY', refuel: { allowed: true, full: false, atPump: true, cost: 40 } })
  assert.equal(a.scope.refuelLit(a.scope.data), true)
  a.state({ state: 'READY', refuel: { allowed: true, full: true, atPump: true } })
  assert.equal(a.scope.refuelLit(a.scope.data), false, 'not with a full tank')
  a.state({ state: 'READY', refuel: { allowed: true, full: false, atPump: false, cost: 90 } })
  assert.equal(a.scope.refuelLit(a.scope.data), false, 'not away from a pump')
})

test('insurance links and licence acknowledgement survive polling', () => {
  const a = app()
  const update = policy => a.state({state:'READY', arrived:true, policy})
  update({current:{cost:226826}})
  assert.ok(!a.scope.dashAlert())
  update({invoice:true})
  assert.ok(!a.scope.dashAlert())
  update({owed:120})
  assert.match(a.scope.dashAlert().title, /debt/)
  const review = {notice:{id:8,previous:'MR',current:'LR'}}
  update(review)
  assert.ok(a.scope.reviewOpen && !a.scope.desk.open)
  a.scope.dismissReview()
  update(review)
  assert.ok(!a.scope.reviewOpen && !a.scope.desk.open)
  const job={...review,illegal:true,job:{id:9}}
  a.state({state:'READY',arrived:true,policy:job,load:{},abandonAllowed:true})
  a.scope.showReview()
  a.scope.changeVehicle()
  assert.equal(a.commands.at(-1),fixed('abandonJob()'))
  a.state({state:'READY',arrived:true,policy:job,load:{},abandonAllowed:true,abandonArmed:true})
  a.scope.changeVehicle()
  assert.ok(!a.scope.desk.open)
  update({...review,illegal:true})
  assert.equal(a.scope.tab,'garage')
  assert.ok(a.scope.desk.open)
})

test('HUD Repair has one entry and distinguishes action, pending and clear', () => {
  const dash = html.slice(html.indexOf('class="ef-dash"'), html.indexOf('class="ef-corner"'))
  assert.equal((dash.match(/>Repair\s/g) || []).length, 1)
  assert.match(dash, /ng-click="openRepair\(\)"/)
  assert.doesNotMatch(dash, /Review repair|invoice due|Checking repair/i)
  const {repairStatus} = app().scope
  assert.equal(repairStatus({current:{reason:'Clean'}}), '')
  assert.equal(repairStatus({current:{waiting:true,units:['truck:a']}}), 'amber')
  assert.equal(repairStatus({invoice:true}), '')
  assert.equal(repairStatus({pending:true}), 'amber')
  assert.equal(repairStatus({invoice:true,current:{waiting:true,id:1}}), 'amber')
  assert.equal(repairStatus({current:{cost:0,id:1}}), '')
  assert.equal(repairStatus({current:{retry:true}}), 'red')
  assert.equal(repairStatus({current:{historical:true}}), '')
  assert.equal(repairStatus({current:{historical:true,units:['truck:a'],waiting:true}}), 'amber')
})

test('HUD Repair opens over the world for the driven vehicle and only submits one existing payment action', () => {
  assert.match(html, /repair.open && data.policy/)
  assert.match(html, /Processing vehicle repairs/)
  assert.match(html, /Damage &amp; Repair/)
  assert.match(html, /Due at contract end/)
  assert.doesNotMatch(html, /Native valuation pending|Pending native valuation/i)
  assert.ok(html.includes('repair.quote.points}} pts · {{data.policy.after}} left'))
  assert.ok(html.includes('0 pts deducted · {{data.policy.score}} left'))
  const garage = html.slice(html.indexOf('class="ef-garage"'))
  assert.equal(garage.split("data.policy ? openRepair() : gTool('repair')").length-1,1)
  assert.ok(html.includes('ng-click="openRepair()">Damage &amp; Repair'))
  assert.ok(!garage.includes("setTab('insurance') : gTool('repair')"))
  for (const action of ['claim','full']) {
    assert.ok(html.includes(`ng-disabled="!canRepair('${action}')" ng-click="policyAction('${action}')"`))
    const a = app(), s = a.scope
    const show = (key,extra={}) => a.state({state:'READY',arrived:true,policy:{confirmed:true,cash:8000,
      units:[{key,id:1,model:'pickup'}],current:{units:[key],waiting:true},...extra}})
    show('truck:a')
    s.openRepair()
    s.openRepair()
    assert.ok(!s.desk.open && s.repair.open)
    assert.equal(s.repair.vehicle.key,'truck:a')
    assert.equal(a.commands.filter(v=>v===fixed("policyAction('quote')")).length,1)
    show('truck:a',{pending:true})
    assert.ok(!s.canRepair('claim') && !s.canRepair('full'))
    show('truck:a',{invoice:true,current:{units:['truck:a'],waiting:true,id:4}})
    assert.ok(!s.canRepair('claim') && !s.canRepair('full'))
    const old = {units:['truck:a'],signature:'truck:a@1',id:5,cost:900,charge:900}
    show('truck:b',{current:old,quote:old})
    assert.ok(!s.repair.open && !s.repair.quote)
    show('truck:b')
    s.openRepair()
    assert.equal(s.repair.vehicle.key,'truck:b')
    const q = {units:['truck:b'],signature:'truck:b@1',id:6,cost:6720,charge:130,insurer:6590,points:1,assisted:true,remainingLimit:130,job:49}
    show('truck:b',{current:q,quote:q,problem:'Assembly'})
    assert.ok(!s.canRepair('claim') && !s.canRepair('full'))
    show('truck:b',{current:q,quote:q,restored:true})
    assert.equal(s.repair.quote.id,6)
    assert.ok(s.canRepair(action))
    const count = a.commands.length
    s.policyAction(action)
    s.policyAction(action)
    s.openRepair()
    s.policyAction(action==='full'?'claim':'full')
    assert.deepEqual(a.commands.slice(count),[fixed(`policyAction('${action}')`)])
  }
})

test('Parts counter waits for the same repair popup before opening the native selector', () => {
  const a = app()
  const policy = {confirmed:true,units:[{id:2,key:'truck:x'}],current:{units:['truck:x'],waiting:true}}
  a.state({state:'READY',arrived:true,policy})
  a.scope.openDesk('garage')
  a.scope.openPartsMenu()
  assert.equal(a.commands.at(-1),fixed('openRepairCheckedParts()'))
  a.state({state:'READY',arrived:true,policy:{...policy,partsPrompt:1}})
  assert.ok(a.scope.repair.open && !a.scope.desk.open)
  assert.equal(a.commands.at(-1),fixed("policyAction('quote')"))
  assert.equal(a.scope.repairStatus({current:{reason:'No outstanding damage.'}}),'')
})

test('restored vehicle keeps a passive repair indicator and the Learner review shows retained points', () => {
  const a = app()
  const policy = {restored:true,current:{cost:1389}}
  assert.equal(a.scope.dashAlert({policy}),null)
  assert.equal(a.scope.repairStatus(policy),'red')
  assert.match(html,/dashAlert\(data\).tab === 'repair' \? openRepair\(\)/)
  assert.match(html,/Learner Licence Review/)
  assert.match(html,/data.policy.notice.points}} Licence Points restored/)
  assert.match(html,/ng-if="repair.quote.discount > 0"/)
  assert.match(html,/Base repair discount/)
})
