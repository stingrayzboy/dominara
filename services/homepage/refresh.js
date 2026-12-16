// Keep links usable without JavaScript. Refresh only the inventory, preserving focus.
async function refresh() {
  if (document.hidden) return;
  const apps = document.getElementById("apps");
  try {
    const response = await fetch("/", { cache: "no-store", signal: AbortSignal.timeout(10000) });
    if (!response.ok) throw new Error();
    const page = new DOMParser().parseFromString(await response.text(), "text/html");
    const next = page.getElementById("apps");
    if (!apps.isEqualNode(next)) {
      const focused = document.activeElement.href;
      apps.replaceChildren(...next.children);
      document.getElementById("count").textContent = page.getElementById("count").textContent;
      Array.from(apps.children).find(link => focused && link.href === focused)?.focus();
    }
  } catch {
    apps.textContent = "Connection lost. Retrying…";
    document.getElementById("count").textContent = "–";
  }
}
setInterval(refresh, 15000);
document.addEventListener("visibilitychange", refresh);
