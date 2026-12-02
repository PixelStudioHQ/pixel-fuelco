// pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
// The prompt, the objective line and the progress bar, drawn here because the game's own text has no Arabic.
// Shown over the game without focus; hidden while a screen is open.

window.PxHud = (() => {
    const root = document.getElementById('hud');
    const { esc } = PX;
    const parts = { prompt: null, progress: null, objective: null };

    function render() {
        const p = parts.prompt;
        const g = parts.progress;
        const o = parts.objective;
        root.innerHTML = `
            ${o ? `<div class="hud-objective"><b>${esc(o.title || '')}</b><span>${esc(o.text)}</span>${o.extra ? `<span class="num">${esc(o.extra)}</span>` : ''}</div>` : ''}
            <div class="hud-bottom">
                ${g ? `<div class="hud-progress"><div class="hud-progress-top"><span>${esc(g.label)}</span><b class="num">${esc(`${g.pct}%`)}</b></div>
                    <div class="hud-bar"><i style="width:${Math.max(0, Math.min(100, g.pct))}%"></i></div></div>` : ''}
                ${p ? `<div class="hud-prompt"><kbd>${esc(p.key)}</kbd><span>${esc(p.text)}</span></div>` : ''}
            </div>`;
        root.hidden = !p && !g && !o;
    }

    return {
        set(kind, data) {
            if (!(kind in parts)) return;
            parts[kind] = data || null;
            render();
        },
    };
})();
