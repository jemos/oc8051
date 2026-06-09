// Render all <script type="WaveDrom"> blocks after the page loads.
// Each script is wrapped in a .wavedrom-wrapper div first so CSS can target it
// without affecting Mermaid or other SVGs on the page.
// MkDocs Material fires DOMContentSwitched on soft navigation.
function renderWaveDrom() {
  if (typeof WaveDrom === "undefined") return;
  document.querySelectorAll('script[type="WaveDrom"]').forEach(function (el) {
    if (el.closest(".wavedrom-wrapper")) return; // already wrapped
    var wrapper = document.createElement("div");
    wrapper.className = "wavedrom-wrapper";
    el.parentNode.insertBefore(wrapper, el);
    wrapper.appendChild(el);
  });
  WaveDrom.ProcessAll();
}
document.addEventListener("DOMContentLoaded", renderWaveDrom);
document.addEventListener("DOMContentSwitched", renderWaveDrom);
