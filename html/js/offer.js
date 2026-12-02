// pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
// An offer from the player next to you: a job at their station, or the station itself. Accept or decline.

window.PxOffer = (() => {
    const root = document.getElementById('offer');
    const { t, esc } = PX;
    let busy = false;

    function render(data) {
        PX.applyBrand(root, 'FUEL');
        const title = data.kind === 'transfer' ? t('ui_of_offer_transfer_title') : t('ui_of_offer_hire_title');
        const body = data.kind === 'transfer'
            ? t('ui_of_offer_transfer', { name: data.from, station: data.station })
            : t('ui_of_offer_hire', { name: data.from, station: data.station, role: data.role || '' });
        root.innerHTML = `
            <section class="panel offer-card" role="dialog" aria-label="${esc(title)}">
                <header class="panel-head"><h3>${esc(title)}</h3></header>
                <p class="offer-body" dir="auto">${esc(body)}</p>
                <p class="note">${esc(t('ui_of_offer_note'))}</p>
                <div class="row-actions end">
                    <button type="button" class="btn ghost" data-act="decline">${esc(t('ui_of_offer_decline'))}</button>
                    <button type="button" class="btn primary" data-act="accept">${esc(t('ui_of_offer_accept'))}</button>
                </div>
            </section>`;
    }

    root.addEventListener('click', async (event) => {
        const btn = event.target.closest('[data-act]');
        if (!btn || busy) return;
        busy = true;
        btn.classList.add('loading');
        await PX.post('offer:answer', { accept: btn.dataset.act === 'accept' });
        busy = false;
    });

    return {
        open(data) { busy = false; render(data); },
        close() { root.innerHTML = ''; },
    };
})();
