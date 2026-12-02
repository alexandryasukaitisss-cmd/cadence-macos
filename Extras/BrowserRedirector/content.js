(() => {
  "use strict";
  const page = new URL(location.href);
  if (window !== window.top ||
      !["https://music.apple.com", "https://podcasts.apple.com"].includes(page.origin) ||
      page.username || page.password || page.searchParams.getAll("cadence_web").includes("1")) return;

  const appLink = "cadence://open?url=" + encodeURIComponent(page.href);
  const webLink = new URL(page);
  webLink.searchParams.set("cadence_web", "1");
  const ru = navigator.language.toLowerCase().startsWith("ru");

  function addBanner() {
    const host = document.createElement("aside");
    host.setAttribute("aria-label", "Cadence");
    Object.assign(host.style, {
      position: "fixed", inset: "8px auto auto 50%", transform: "translateX(-50%)",
      zIndex: "2147483647", maxWidth: "calc(100vw - 24px)"
    });
    const panel = document.createElement("nav");
    Object.assign(panel.style, {
      display: "flex", flexWrap: "wrap", justifyContent: "center", gap: "4px 14px",
      padding: "7px 12px", border: "1px solid GrayText", borderRadius: "8px",
      colorScheme: "light dark", background: "Canvas", color: "CanvasText",
      font: "13px/1.5 system-ui, sans-serif"
    });
    for (const [label, href] of [
      [ru ? "Открыть в Cadence" : "Open in Cadence", appLink],
      [(ru ? "Открыть в браузере" : "Stay in browser") + " (" + page.hostname + ")", webLink.href]
    ]) {
      const link = document.createElement("a");
      link.textContent = label;
      link.href = href;
      link.style.color = "LinkText";
      panel.append(link);
    }
    host.attachShadow({ mode: "open" }).append(panel);
    document.documentElement.append(host);
  }

  if (document.documentElement) addBanner();
  else {
    const ready = new MutationObserver(() => {
      if (!document.documentElement) return;
      ready.disconnect();
      addBanner();
    });
    ready.observe(document, { childList: true });
  }
  // One attempt per document. A browser prompt, denied handoff, or missing app leaves the web page usable.
  location.assign(appLink);
})();
