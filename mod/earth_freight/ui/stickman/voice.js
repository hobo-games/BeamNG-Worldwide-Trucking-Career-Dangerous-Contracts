import { maneuverIcon } from './navigation.js';

const prompts = {
  left: 'Turn left', right: 'Turn right',
  'slight-left': 'Bear left', 'slight-right': 'Bear right',
  'sharp-left': 'Turn sharply left', 'sharp-right': 'Turn sharply right',
  'keep-left': 'Keep left', 'keep-right': 'Keep right',
  'uturn-left': 'Make a U-turn', 'uturn-right': 'Make a U-turn',
  'round-left': 'Take the roundabout', 'round-right': 'Take the roundabout',
  arrive: 'Reach the end of the driving route'
};

function instruction(step) {
  const maneuver = step.maneuver?.toUpperCase().replaceAll('-', '_') || '';
  if (maneuver === 'ROUNDABOUT' && step.exit) return 'At the roundabout, take exit ' + step.exit;
  if (maneuver === 'ROUNDABOUT_EXIT') return 'Exit the roundabout';
  return prompts[maneuverIcon(maneuver)] ??
    (maneuver.startsWith('MERGE') ? 'Merge' : maneuver === 'STRAIGHT' ? 'Continue straight' : null);
}

function spokenDistance(metres) {
  if (metres >= 1000) return (metres / 1000).toFixed(1) + ' kilometres';
  const interval = metres >= 200 ? 25 : 10;
  return Math.round(metres / interval) * interval + ' metres';
}

export class VoiceGuidance {
  constructor(synthesis, Utterance, onStatus = () => {}) {
    this.synthesis = synthesis;
    this.Utterance = Utterance;
    this.onStatus = onStatus;
    this.enabled = false;
    this.waitingForInteraction = false;
    this.ready = false;
    this.announced = new Map();
    this.hazards = new Map();
    this.reset();
    synthesis?.getVoices?.();
    synthesis?.addEventListener?.('voiceschanged', () => {
      if (this.enabled && !this.ready) this.onStatus();
    });
  }

  get available() {
    return typeof this.synthesis?.speak === 'function' &&
      typeof this.synthesis?.cancel === 'function' && typeof this.Utterance === 'function';
  }

  setEnabled(enabled, { announce = true, needsInteraction = false } = {}) {
    this.enabled = this.available && enabled;
    this.ready = false;
    this.waitingForInteraction = this.enabled && needsInteraction;
    if (!this.enabled) this.cancel();
    else if (announce && !this.waitingForInteraction) this.speak('Voice guidance on.', undefined, 'activation');
  }

  resume(probe = false) {
    this.waitingForInteraction = false;
    if (probe && this.enabled && !this.ready) this.speak('Voice guidance on.', undefined, 'activation');
  }

  test() {
    if (!this.enabled) return;
    this.resume();
    this.speak('STICKMAN navigation voice guidance is ready.', undefined, 'test');
  }

  notify(message) {
    if (this.enabled && !this.waitingForInteraction && this.kind !== 'test') this.speak(message);
  }

  reset() {
    this.announced.clear();
    this.hazards.clear();
    this.arrivalAnnounced = false;
    this.pause();
  }

  pause() {
    if (!['test', 'activation'].includes(this.kind)) this.cancel();
    this.lastFix = null;
    this.speed = 0;
    this.cue = null;
  }

  cancel() {
    if (!this.utterance) return;
    clearTimeout(this.timer);
    this.utterance = null;
    this.kind = null;
    this.synthesis.cancel();
  }

  speak(text, onBlocked = () => {}, kind = 'guidance') {
    this.cancel();
    const utterance = new this.Utterance(text);
    this.utterance = utterance;
    this.kind = kind;
    const finish = () => {
      if (this.utterance !== utterance) return false;
      clearTimeout(this.timer);
      this.utterance = null;
      this.kind = null;
      return true;
    };
    const started = () => {
      if (!this.ready) {
        this.ready = true;
        this.onStatus();
      }
    };
    utterance.onstart = () => { if (this.utterance === utterance) started(); };
    utterance.onend = () => { if (finish()) started(); };
    const failed = event => {
      if (finish()) {
        this.ready = false;
        this.waitingForInteraction = true;
        onBlocked();
        if (event?.error === 'timeout') this.synthesis.cancel();
        this.onStatus();
      }
    };
    utterance.onerror = failed;
    this.timer = setTimeout(() => failed({ error: 'timeout' }), 15_000);
    this.timer.unref?.();
    try {
      this.synthesis.speak(utterance);
    } catch {
      utterance.onerror();
    }
  }

  update(guide, progress, timestamp) {
    if (!guide || !['guiding', 'arrived'].includes(guide.status)) {
      this.pause();
      return;
    }

    const previous = this.lastFix;
    this.lastFix = { progress, timestamp };
    if (previous) {
      const elapsed = (timestamp - previous.timestamp) / 1000;
      if (elapsed >= 0.25 && elapsed <= 5) {
        const speed = (progress - previous.progress) / elapsed;
        // Give faster samples immediate weight. Let the estimate decay through brief GPS plateaus.
        this.speed = speed >= 0 && speed <= 75 ? Math.max(speed, this.speed * 0.6) : 0;
      } else if (elapsed > 5) {
        this.speed = 0;
      }
    }

    if (guide.status === 'arrived') {
      if (this.enabled && !this.waitingForInteraction && this.kind !== 'test' && !this.arrivalAnnounced) {
        this.arrivalAnnounced = true;
        this.speak('You have reached the end of the driving route.', () => { this.arrivalAnnounced = false; });
      }
      return;
    }

    const { step, nextMetres } = guide;
    if (this.cue && this.cue !== step && this.kind === 'guidance') this.cancel();
    this.cue = step;
    if (!this.enabled || this.waitingForInteraction || this.kind === 'test' || !step) return;

    const { hazard } = guide;
    const hazardPhase = hazard?.type === 'ferry' && hazard.metres <= 5000
      ? hazard.metres <= 200 ? 3 : hazard.metres <= 1000 ? 2 : 1
      : 0;
    const announcedHazard = this.hazards.get(hazard?.id) || 0;
    const hazardPrompt = hazardPhase > announcedHazard
      ? hazard.metres < 12 ? 'Ferry crossing here.' : 'Ferry crossing ahead in ' + spokenDistance(hazard.metres) + '.'
      : '';
    const announced = this.announced.get(step) || 0;
    const prompt = instruction(step);
    const early = Math.max(250, this.speed * 22);
    const near = Math.max(45, this.speed * 8);
    const phase = Number.isFinite(nextMetres) ? nextMetres <= near ? 2 : nextMetres <= early ? 1 : 0 : 0;
    const turnPrompt = prompt && phase > announced ? nextMetres < 12 ? prompt + ' now.'
      : prompt + ' in ' + spokenDistance(nextMetres) + '.' : '';
    if (!hazardPrompt && !turnPrompt) return;
    if (turnPrompt) this.announced.set(step, phase);
    if (hazardPrompt) this.hazards.set(hazard.id, hazardPhase);
    this.speak([hazardPrompt, turnPrompt].filter(Boolean).join(' '), () => {
      if (turnPrompt) this.announced.set(step, announced);
      if (hazardPrompt) this.hazards.set(hazard.id, announcedHazard);
    }, hazardPrompt ? 'hazard' : 'guidance');
  }
}
