// 通用弹窗：支持标题 / 内容 HTML / 确认·取消回调
// onConfirm 返回 false 可阻止关闭（用于表单校验失败）
// 返回 { close, el }，调用方可手动关闭（如异步操作完成后）
export function openModal({ title, content, confirmText, cancelText = "取消", onConfirm, onCancel }) {
  const mask = document.createElement("div");
  mask.className = "modal-mask";
  const hasConfirm = !!confirmText;

  mask.innerHTML = `
    <div class="modal-card" role="dialog" aria-modal="true">
      <h3>${title ?? ""}</h3>
      <div class="modal-body">${content ?? ""}</div>
      <div class="modal-footer">
        ${hasConfirm
          ? `<button type="button" class="btn modal-cancel">${cancelText}</button><button type="button" class="btn modal-confirm">${confirmText}</button>`
          : `<button type="button" class="btn modal-confirm">关闭</button>`}
      </div>
    </div>`;

  const close = () => mask.remove();

  mask.querySelector(".modal-confirm").onclick = () => {
    if (hasConfirm && typeof onConfirm === "function") {
      const keep = onConfirm(mask);
      if (keep === false) return;
    }
    close();
  };
  const cancelBtn = mask.querySelector(".modal-cancel");
  if (cancelBtn) {
    cancelBtn.onclick = () => {
      if (typeof onCancel === "function") onCancel(mask);
      close();
    };
  }
  mask.onclick = (e) => {
    if (e.target === mask) {
      if (hasConfirm && typeof onCancel === "function") onCancel(mask);
      close();
    }
  };

  document.body.appendChild(mask);
  return { close, el: mask };
}
