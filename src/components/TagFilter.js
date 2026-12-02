export function renderTagFilter(el, { tags = [], selected = [], onChange }) {
  el.innerHTML = tags
    .filter((t) => t.enabled)
    .map((t) => `<span class="tag" data-id="${t.id}" style="${selected.includes(t.id) ? "background:var(--brand);color:#fff" : ""}">${t.label}</span>`)
    .join("");
  el.querySelectorAll(".tag").forEach((s) =>
    s.addEventListener("click", () => onChange?.(s.dataset.id))
  );
}