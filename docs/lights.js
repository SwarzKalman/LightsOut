// The lamp switches between the light and the dark look. Loaded in the head, so the page does not flash.
(() => {
    const root = document.documentElement;
    const saved = (() => { try { return localStorage.getItem("lights"); } catch { return null; } })();
    const isDark = matchMedia("(prefers-color-scheme: dark)");

    const show = (lights) => {
        root.dataset.lights = lights;
        for (const button of document.querySelectorAll(".lights")) {
            button.textContent = lights === "on" ? "Lights on" : "Lights off";
            button.setAttribute("aria-pressed", lights === "on");
        }
    };
    let chosen = saved === "on" || saved === "off" ? saved : null;
    const update = () => show(chosen ?? (isDark.matches ? "off" : "on"));
    const toggle = () => {
        chosen = root.dataset.lights === "on" ? "off" : "on";
        try { localStorage.setItem("lights", chosen); } catch { /* It still works until the page is closed. */ }
        update();
    };

    update();
    isDark.addEventListener("change", update);
    document.addEventListener("DOMContentLoaded", () => {
        update();
        for (const lamp of document.querySelectorAll(".lights, .lamp")) lamp.addEventListener("click", toggle);
    });
})();
