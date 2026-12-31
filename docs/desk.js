// Lets visitors try the panel. It follows the same rules as the app.
(() => {
    const scene = document.querySelector(".scene");
    const status = document.querySelector(".panel [role=status]");
    const buttons = [...document.querySelectorAll(".panel button")];
    const states = { external: "active", mac: "active" };
    const texts = {
        external: ["The monitor is off. Its window moved to the MacBook.", "The monitor is blacked out: still connected, but dark."],
        mac: ["The MacBook screen is off. Its window moved to the monitor.", "The MacBook screen is blacked out: still connected, but dark."],
    };
    const hasKeyboard = matchMedia("(hover: hover)").matches;
    const isLast = (display) => Object.keys(states).every((other) => other === display || states[other] !== "active");

    const show = (message) => {
        for (const button of buttons) {
            const { display } = button.dataset;
            const state = states[display];
            const isLocked = state === "active" && isLast(display);
            button.dataset.state = isLocked ? "locked" : state;
            button.firstElementChild.textContent = (isLocked ? "🔒 " : "") + state[0].toUpperCase() + state.slice(1);
            scene.dataset[display] = state === "active" ? "on" : "off";
        }
        status.textContent = message;
    };

    for (const button of buttons) {
        button.addEventListener("click", (event) => {
            const { display } = button.dataset;
            if (states[display] !== "active") {
                states[display] = "active";
                show("Both displays are on, and the window is back in its place.");
            } else if (isLast(display)) {
                show("This is the last display that is on, so it stays on.");
            } else {
                states[display] = event.shiftKey ? "blacked out" : "disabled";
                show(texts[display][event.shiftKey ? 1 : 0]);
            }
        });
    }
    show(hasKeyboard ? "Click “Active” to turn a display off. Hold Shift to black it out." : "Tap “Active” to turn a display off.");
})();
