// In a browser: plays samples by their number, on the browser's audio thread. As src/speaker.rs.

const RATE = 48000;
let audio, node;

const TAPE = `registerProcessor("tape", class extends AudioWorkletProcessor {
    constructor() {
        super();
        this.length = 65536;
        this.samples = new Float32Array(2 * this.length);
        this.numbers = new Float64Array(this.length).fill(-1); // what is not there in time is a gap
        this.gain = 0; // fades gaps out and in: a jump is a click
        this.last = [0, 0];
        this.port.onmessage = ({ data: [at, samples] }) => {
            for (let k = 0; 2 * k < samples.length; k++) {
                const i = (at + k) % this.length;
                this.samples[2 * i] = samples[2 * k];
                this.samples[2 * i + 1] = samples[2 * k + 1];
                this.numbers[i] = at + k;
            }
        };
    }
    process(_, [out]) {
        for (let k = 0; k < out[0].length; k++) {
            const i = (currentFrame + k) % this.length, here = this.numbers[i] === currentFrame + k;
            if (here) this.last = [this.samples[2 * i], this.samples[2 * i + 1]];
            this.gain = Math.min(1, Math.max(0, this.gain + (here ? 1 : -1) / 480));
            for (let c = 0; c < out.length; c++) out[c][k] = this.gain * this.last[c];
        }
        return true;
    }
});`;

// Call this from a click or a key: browsers allow no sound before one.
export function toggle() {
    if (audio?.state === "running") {
        audio.suspend();
    } else if (audio) {
        audio.resume();
    } else {
        // Also when an iPhone's switch is on silent, as a video.
        if (navigator.audioSession) navigator.audioSession.type = "playback";
        audio = new AudioContext({ sampleRate: RATE, latencyHint: "interactive" });
        audio.onstatechange = () => document.dispatchEvent(new CustomEvent("sound", { detail: audio.state === "running" }));
        audio.resume();
        audio.audioWorklet.addModule(URL.createObjectURL(new Blob([TAPE], { type: "text/javascript" }))).then(() => {
            node = new AudioWorkletNode(audio, "tape", { numberOfInputs: 0, outputChannelCount: [2] });
            node.connect(audio.destination);
        });
    }
}

export const on = () => audio?.state === "running" && node !== undefined;

export const now = () => Math.round(audio.currentTime * RATE);

export const delay = () => ((audio.baseLatency || 0) + (audio.outputLatency || 0)) * RATE;

// `samples` looks into the memory of the wasm: copy it.
export function play(at, samples) {
    const copy = samples.slice();
    node.port.postMessage([at, copy], [copy.buffer]);
}
