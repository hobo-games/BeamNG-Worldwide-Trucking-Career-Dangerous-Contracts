import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import vm from 'node:vm'

const APP = '../mod/earth_freight/ui/modules/apps/TruckingCareerDC/'
const source = readFileSync(new URL(APP + 'app.js', import.meta.url), 'utf8')
const html = readFileSync(new URL(APP + 'app.html', import.meta.url), 'utf8')
const help = readFileSync(new URL(APP + 'help.txt', import.meta.url), 'utf8')
const fixed = body => 'if earthFreight_core then earthFreight_core.' + body + ' end'
// Just enough of a page for the parts bill box: elements with text, style, children and a click.
function page() {
  const make = tag => ({
    tag, children: [], style: {}, attributes: {}, textContent: '', parentNode: null,
    setAttribute(k, v) { this.attributes[k] = v },
    appendChild(child) { child.parentNode = this; this.children.push(child); return child },
    removeChild(child) { this.children = this.children.filter(c => c !== child); child.parentNode = null; return child }
  })
  return { body: make('body'), createElement: make }
}
function app(storage, element, extra) {
  const commands = [], handlers = {}, root = {}, timers = new Map(), timeouts = [], document = page()
  let definition, clock = 0
  const scope = { $on: (name, fn) => { handlers[name] = fn }, $evalAsync: fn => fn() }
  vm.runInNewContext(source, {
    angular: { module(name) {
      assert.equal(name, 'beamng.apps')
      return { directive(id, factory) { assert.equal(id, 'earthFreightHud'); definition = factory.at(-1)({ $on: (name, fn) => { root[name] = fn } }) } }
    } },
    bngApi: { engineLua: command => commands.push(command) },
    setInterval: fn => { timers.set(1, fn); return 1 },
    clearInterval: id => timers.delete(id), Date: { now: () => clock },
    setTimeout: (fn, ms) => { timeouts.push({ fn, ms }); return timeouts.length },
    window: storage ? { localStorage: storage } : {}, document, ...(extra || {})
  })
  definition.link(scope, element)
  const state = data => handlers.EarthFreightState({}, data)
  const a = { scope, commands, handlers, root, document, timers, timeouts, state, advance: ms => { clock += ms; for (const tick of timers.values()) tick() } }
  // BeamNG rebuilds the app when a menu closes: the old one is destroyed and a new one linked.
  a.remount = () => {
    handlers.$destroy()
    a.scope = { $on: (name, fn) => { handlers[name] = fn }, $evalAsync: fn => fn() }
    definition.link(a.scope, element)
    return a
  }
  return a
}

export { app, fixed, help, html, source }
