// Excerpt from app/javascript/controllers/bound-input_controller.js (Piccolo). Shared for portfolio review; see NOTICE.md.

import {Controller} from "@hotwired/stimulus";
import {Turbo} from "@hotwired/turbo-rails";

// ms to wait after the last change before patching, keyed by the input's `type` property.
// Blur always patches immediately, so the longer delays are only a backup for fields that rely on blur.
const DELAY_PER_TYPE = {
    text: 400,
    textarea: 400,
    "select-one": 400,
    checkbox: 0,
    // we handle these with blur and even if they disconnect, but it just helps make them feel responsive
    // plus we refocus and reselect the input so they aren't 'kicked out' when the frame is replaced
    number: 4000,
    date: 4000,
    time: 4000
}
const DEFAULT_DELAY = 400

const nextAnimationFrame = () => new Promise((resolve) => requestAnimationFrame(resolve))

function captureFocus() {
    const element = document.activeElement
    if (!element?.id) return null

    return {
        element,
        id: element.id,
        value: element.value,
        selectionStart: element.selectionStart,
        selectionEnd: element.selectionEnd,
    }
}

// When a turbo stream replaces the element the user is in, focus the replacement and restore the selection.
function restoreFocus(saved) {
    if (!saved || saved.element.isConnected) return
    if (document.activeElement && document.activeElement !== document.body) return

    const element = document.getElementById(saved.id)
    if (!element) return

    // refocus and re-select
    element.focus()
    element.select()
    // selectionStart is null for inputs like number and date, where setSelectionRange throws
    if (typeof saved.selectionStart === "number") {
        element.setSelectionRange(saved.selectionStart, saved.selectionEnd)
    }
}

export default class extends Controller {

    // any <input> tag or <textarea> or <select>
    static targets = ["input"]

    static values = {
        recordId: String,
        modelName: String,
        modelNamePlural: String,
        attribute: String,
        additionalParams: Object,
        attributeIsAssociation: Boolean,
        delay: Number
    }

    base_url = '/api/';
    url;
    savedValue; // stores the last successfully saved value
    timeoutId = null;
    pendingValue; // value in process of update
    parsedAdditionalParams = {};

    initialize() {
        this.url = `${this.base_url}${this.modelNamePluralValue}/${this.recordIdValue}`
        this.parsedAdditionalParams = this.resolveAdditionalParams()
        this.savedValue = this.currentValue()
        this.flushIfHidden = () => {
            if (document.visibilityState === "hidden") this.flush()
        }
    }

    connect() {
        // disconnect() doesn't run when the tab is closed, reloaded, or left with a full page load
        document.addEventListener("visibilitychange", this.flushIfHidden)
    }

    disconnect() {
        document.removeEventListener("visibilitychange", this.flushIfHidden)
        // the element can be swapped out by a turbo stream or a navigation with a save still pending
        this.flush()
    }

    // everything should call this
    handleChange(event) {
        // Firefox on macOS doesn't focus a number input when its spinner arrows are clicked, so blur would never fire
        if (event.type === "input" && document.activeElement !== this.inputTarget) {
            this.inputTarget.focus()
        }

        const value = this.currentValue()
        this.clearPending()
        if (value === this.savedValue) return

        if (event.type === "blur" || this.delay === 0) {
            this.save(value)
        } else {
            this.pendingValue = value
            this.timeoutId = setTimeout(() => this.flush(), this.delay)
        }
    }

    get delay() {
        if (this.hasDelayValue) return this.delayValue

        return DELAY_PER_TYPE[this.inputTarget.type] ?? DEFAULT_DELAY
    }

    currentValue() {
        return this.inputTarget.type === "checkbox" ? this.inputTarget.checked : this.inputTarget.value
    }

    flush() {
        if (this.timeoutId === null) return

        const value = this.pendingValue
        this.clearPending()
        this.save(value)
    }

    clearPending() {
        clearTimeout(this.timeoutId)
        this.timeoutId = null
        this.pendingValue = undefined
    }

    save(value) {
        this.savedValue = value
        this.patchData(this.url, this.jsonBody(this.modelNameValue, value))
            .then((response) => {
                if (!response.ok) this.forgetSavedValue(value)
            })
            .catch(() => this.forgetSavedValue(value))
    }

    // Clears the savedValue, for example when the PATCH fails.
    // The next change can retry the save API call using the pendingValue
    forgetSavedValue(value) {
        if (this.savedValue === value) this.savedValue = undefined
    }

    // HTTP/JSON FUNCTIONS

    jsonBody(modelName, value, options = {}) {
        // we need to append '_id' to the key for setting a new record from the API
        if (this.attributeIsAssociationValue) {
            return {[modelName]: {[this.attributeValue + '_id']: value, ...options}}
        } else {
            return {[modelName]: {[this.attributeValue]: value, ...options}}
        }
    }

    async patchData(url = "", data = {}) {
        const response = await fetch(url, {
            method: "PATCH",
            mode: "same-origin",
            cache: "no-cache",
            credentials: "same-origin",
            // lets a save started by disconnect() finish if the page is navigating away
            keepalive: true,
            headers: {
                "Content-Type": "application/json",
                "Accept": "text/vnd.turbo-stream.html, application/json",
            },
            referrerPolicy: "no-referrer",
            redirect: "manual",
            body: JSON.stringify({...data, ...this.parsedAdditionalParams}),
        });

        // If the server responds with any Turbo Stream, render it so the DOM updates.
        const contentType = response.headers.get("Content-Type") || "";
        if (contentType.includes("turbo-stream")) {
            const html = await response.text();
            const focus = captureFocus();
            Turbo.renderStreamMessage(html);
            // stream actions are applied on the next animation frame, so wait one extra frame to run after them
            await nextAnimationFrame();
            await nextAnimationFrame();
            restoreFocus(focus);
        }

        return response;
    }

    resolveAdditionalParams() {
        if (!this.hasAdditionalParamsValue) return {};

        const params = this.additionalParamsValue;
        if (params && typeof params === "object" && !Array.isArray(params)) {
            return params;
        }

        if (typeof params === "string" && params.trim().length > 0) {
            try {
                const parsed = JSON.parse(params);
                if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
                    return parsed;
                }
            } catch (_error) {
                console.warn("Invalid bound-input additionalParams JSON");
            }
        }

        return {};
    }
}
