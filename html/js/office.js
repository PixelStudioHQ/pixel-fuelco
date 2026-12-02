// pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
// The station office: the brand's back-office terminal on the wall. Six keys under the glass, F1 to F6,
// each with one job. The label on the glass, the rubber key under it and the keyboard key all do the same.

window.PxOffice = (() => {
    const root = document.getElementById('office');
    const { t, esc, money, price, num } = PX;
    let data = null;
    let confirming = false;
    let busy = false;
    let safeAccount = 'cash';
    let keymap = [];

    const n = (value) => `<span class="num">${esc(value)}</span>`;
    const can = (perm) => !!(data && data.perms && data.perms[perm]);

    function buyPrice() {
        if (data.status === 'state') return data.station.statePrice;
        if (data.status === 'listed') return data.listPrice;
        return null;
    }

    // why the Buy key is off, or ''
    function blocker() {
        const cost = buyPrice();
        if (cost === null || data.role) return '';
        if (data.ownedCount >= data.maxPerPlayer) return t('ui_of_at_max', { max: data.maxPerPlayer });
        if (data.balance - cost < 0) return t('ui_of_short', { amount: money(cost - data.balance) });
        return '';
    }

    function statusLine() {
        if (data.role) return { lamp: 'ok', text: t('ui_of_status_yours', { role: t(`role_${data.role}`) }) };
        if (data.status === 'state') return { lamp: 'acc', text: t('ui_of_status_state') };
        if (data.status === 'listed') return { lamp: 'acc', text: t('ui_of_status_listed', { owner: data.ownerName || '—' }) };
        return { lamp: '', text: t('ui_of_status_owned', { owner: data.ownerName || '—' }) };
    }

    // The six keys. Each one: { act, label, note, primary, off }. A key the player can't use stays in place,
    // greyed, with a short note saying why, so the device never shows a dead key.
    function keys() {
        const staff = !!data.role;
        const staffOnly = t('ui_of_k_staff_only');
        const notRole = t('ui_of_k_not_role');
        const k = (act, label, note = '', primary = false, off = false) => ({ act, label, note, primary, off });

        if (!staff) {
            const cost = buyPrice();
            if (cost !== null && confirming) {
                return [
                    k('confirm', t('ui_of_confirm_buy'), money(cost), true, busy),
                    k('back', t('ui_back'), '', false, busy),
                    k('price', t('ui_of_k_price'), staffOnly, false, true),
                    k('order', t('ui_of_k_order'), staffOnly, false, true),
                    k('ownership', t('ui_of_k_sell'), staffOnly, false, true),
                    k('close', t('ui_of_exit'), 'Esc'),
                ];
            }
            const why = blocker();
            return [
                cost !== null ? k('buy', t('ui_of_buy'), why || money(cost), true, !!why) : k('buy', t('ui_of_buy'), t('ui_of_not_for_sale'), false, true),
                k('tablet', t('ui_of_k_tablet'), staffOnly, false, true),
                k('price', t('ui_of_k_price'), staffOnly, false, true),
                k('order', t('ui_of_k_order'), staffOnly, false, true),
                k('ownership', t('ui_of_k_sell'), staffOnly, false, true),
                k('close', t('ui_of_exit'), 'Esc'),
            ];
        }

        const tb = data.tablet;
        let tablet;
        if (!tb || !tb.allowed) tablet = k('tablet', t('ui_of_k_tablet'), notRole, false, true);
        else if (tb.has) tablet = k('tablet', t('ui_of_k_tablet_ok'), t('ui_of_k_in_inventory'), false, true);
        else tablet = k('tablet', t('ui_of_tablet_buy'), money(tb.price), false, busy);
        const sell = can('sell') || can('transfer');
        return [
            k('manage', t('ui_of_k_manage'), '', true),
            tablet,
            k('price', t('ui_of_k_price'), can('setPrice') ? `${price(data.price)}${PX.perL()}` : notRole, false, !can('setPrice')),
            k('order', t('ui_of_k_order'), can('orderStock') ? '' : notRole, false, !can('orderStock')),
            k('ownership', t('ui_of_k_sell'), sell && data.allowSell ? '' : notRole, false, !(sell && data.allowSell)),
            k('close', t('ui_of_exit'), 'Esc'),
        ];
    }

    // the safe at the terminal: pick cash or bank, type an amount, deposit or withdraw
    function safeForm() {
        const sf = data.safe;
        if (!sf || (!sf.canDeposit && !sf.canWithdraw)) return '';
        const acct = sf.accounts.includes(safeAccount) ? safeAccount : sf.accounts[0];
        return `
            <div class="of-safe">
                <div class="seg">${sf.accounts.map((a) => `
                    <button type="button" class="${a === acct ? 'on' : ''}" aria-pressed="${a === acct}" data-act="safe-account" data-account="${esc(a)}">
                        ${esc(t(`account_${a}`))} <span class="seg-sub">${PX.moneyFig(sf.wallet[a] ?? 0)}</span></button>`).join('')}</div>
                <div class="inline">
                    <input class="input num" type="number" min="1" step="1" max="${sf.max}" data-field="safe-amount" placeholder="${esc(t('ui_tb_amount'))}">
                    ${sf.canDeposit ? `<button type="button" class="btn" data-act="safe-deposit">${esc(t('ui_tb_deposit'))}</button>` : ''}
                    ${sf.canWithdraw ? `<button type="button" class="btn" data-act="safe-withdraw">${esc(t('ui_tb_withdraw'))}</button>` : ''}
                </div>
            </div>`;
    }

    function rightSide() {
        const cost = buyPrice();
        if (data.role) {
            const tb = data.tablet;
            const tablet = tb && tb.allowed
                ? `<div class="of-line">${PX.lamp(tb.has ? 'ok' : 'warn')}<span>${esc(t('ui_of_tablet'))}</span><b>${esc(tb.has ? t('ui_of_tablet_have') : t('ui_of_tablet_missing'))}</b></div>`
                : '';
            return `
                <div class="of-figs">
                    <div><span class="cap">${esc(t('ui_of_pump_price'))}</span><b class="fig-l num">${esc(price(data.price))}<span class="unit"> ${esc(PX.perL())}</span></b></div>
                    ${data.stationBalance !== undefined && data.stationBalance !== null
                        ? `<div><span class="cap">${esc(t('ui_of_safe'))}</span><b class="fig-l num">${PX.moneyFig(data.stationBalance)}</b></div>`
                        : `<div><span class="cap">${esc(t('ui_of_owned_label'))}</span><b class="fig-l num">${num(data.ownedCount)}<span class="unit"> / ${num(data.maxPerPlayer)}</span></b></div>`}
                </div>
                ${safeForm()}
                ${tablet}`;
        }
        if (cost !== null) {
            const account = t(`account_${data.account}`);
            const after = data.balance - cost;
            const why = blocker();
            return `
                <div class="of-price"><span class="cap">${esc(t('ui_of_purchase_price'))}</span><b class="fig-xl num accent">${PX.moneyFig(cost)}</b></div>
                ${confirming
                    ? `<div class="of-confirm"><b>${esc(t('ui_of_confirm_title'))}</b>
                        <p class="note">${esc(t('ui_of_confirm_body', { price: money(cost), account }))}</p>
                        ${data.status === 'listed' ? `<p class="note">${esc(t('ui_of_listing_terms'))}</p>` : ''}</div>`
                    : `<div class="of-ledger">
                        <div class="kv"><span>${esc(t('ui_of_your_balance', { account }))}</span><b class="num">${PX.moneyFig(data.balance)}</b></div>
                        <div class="kv"><span>${esc(t('ui_of_after'))}</span><b class="num ${after < 0 ? 'neg' : ''}">${PX.moneyFig(after)}</b></div>
                        ${why ? `<p class="note neg">${esc(why)}</p>` : ''}
                    </div>`}
                <div class="of-line">${PX.lamp('')}<span>${esc(t('ui_of_pump_price'))}</span><b class="num">${esc(price(data.price) + PX.perL())}</b></div>`;
        }
        return `
            <div class="of-figs single"><div><span class="cap">${esc(t('ui_of_pump_price'))}</span><b class="fig-l num">${esc(price(data.price))}<span class="unit"> ${esc(PX.perL())}</span></b></div></div>
            <p class="note">${esc(t('ui_of_not_for_sale'))}</p>`;
    }

    function render() {
        const s = data.station;
        const b = PX.applyBrand(root, s.brand);
        const status = statusLine();
        const cap = s.capacity || 1;
        const stock = data.status === 'state' ? s.startStock : s.stock;
        const known = stock !== undefined && stock !== null;
        const pct = known ? Math.round((stock / cap) * 100) : 0;
        keymap = keys();

        const soft = keymap.map((key, i) => `
            <button type="button" class="soft ${key.primary ? 'primary' : ''} ${busy && key.primary ? 'loading' : ''}" data-act="${key.act}" ${key.off ? 'disabled' : ''}>
                <em class="num">F${i + 1}</em><span class="soft-text"><span>${esc(key.label)}</span>${key.note ? `<small dir="auto">${esc(key.note)}</small>` : ''}</span>
            </button>`).join('');

        root.innerHTML = `
            <div class="housing terminal">
                ${PX.screws}
                <span class="plate top">${esc(b.name)} · ${esc(t('ui_of_terminal'))}</span>
                ${PX.cfg.credit ? `<span class="plate credit" aria-hidden="true">${esc(PX.cfg.credit)}</span>` : ''}
                <div class="glass of-screen">
                    <header class="topbar">
                        ${PX.wordmark(s.brand)}
                        <div class="station"><b>${esc(t('ui_of_kicker'))}</b></div>
                        <div class="end"><time class="clock num" data-clock></time></div>
                    </header>
                    <div class="of-body">
                        <section class="of-entry">
                            <h1 dir="ltr" class="${s.label.length > 26 ? 'xlong' : s.label.length > 16 ? 'long' : ''}">${esc(s.label)}</h1>
                            <div class="of-status">${PX.lamp(status.lamp)}<b>${esc(status.text)}</b></div>
                            ${known ? `
                            <div class="of-tank">
                                <div class="of-tank-head"><span class="cap">${esc(t(data.status === 'state' ? 'ui_of_start_stock' : 'ui_of_stock_now'))}</span>
                                    <b class="fig-s num">${PX.litersFig(stock).replace(' L<', '<')} / ${PX.litersFig(cap)}</b></div>
                                <div class="of-tank-bar ${pct < 20 ? 'low' : ''}"><i style="width:${Math.min(100, pct)}%"></i></div>
                            </div>` : ''}
                        </section>
                        <section class="of-spec">${rightSide()}</section>
                    </div>
                    <div class="softlabels">${soft}</div>
                </div>
                <div class="of-foot"><span class="plate">${esc(t('ui_of_keys_hint'))}</span></div>
                <div class="hwkeys">${keymap.map((key, i) => `<button type="button" class="hwkey ${key.primary ? 'lit' : ''}" data-act="${key.act}" aria-label="F${i + 1} ${esc(key.label)}" ${key.off ? 'disabled' : ''}><span class="num">F${i + 1}</span></button>`).join('')}</div>
            </div>`;
        tickClock();
    }

    function tickClock() {
        const el = root.querySelector('[data-clock]');
        if (el) el.textContent = new Date().toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' });
    }

    async function buy() {
        if (busy) return;
        busy = true;
        render();
        const result = await PX.post('office:buy', { expected: buyPrice() });
        busy = false;
        confirming = false;
        if (result.ok && result.data) data = result.data;
        render();
        if (!result.ok) PX.toast(result.message || t('err_internal'), 'error');
    }

    async function buyTablet() {
        if (busy) return;
        const ok = await PX.confirm({
            title: t('ui_of_tablet_buy'),
            body: t('ui_of_tablet_confirm', { price: money(data.tablet.price), account: t(`account_${data.tablet.account}`) }),
            confirmLabel: t('ui_of_tablet_buy'),
        });
        if (!ok) return;
        busy = true;
        render();
        const result = await PX.post('office:tablet');
        busy = false;
        if (result.ok && result.data) data = result.data;
        render();
        PX.toast(result.ok ? t('ui_of_tablet_done') : (result.message || t('err_internal')), result.ok ? 'ok' : 'error');
    }

    function run(act) {
        if (act === 'close') PX.post('close');
        else if (act === 'manage') PX.post('office:manage', {});
        else if (act === 'price') PX.post('office:manage', { page: 'price' });
        else if (act === 'order') PX.post('office:manage', { page: 'order' });
        else if (act === 'ownership') PX.post('office:manage', { page: 'ownership' });
        else if (act === 'buy') { confirming = true; render(); }
        else if (act === 'back') { confirming = false; render(); }
        else if (act === 'confirm') buy();
        else if (act === 'tablet') buyTablet();
        else if (act === 'safe-account') { safeAccount = btnAccount; render(); }
        else if (act === 'safe-deposit' || act === 'safe-withdraw') safeMove(act === 'safe-deposit' ? 'deposit' : 'withdraw');
    }

    let btnAccount = null;
    async function safeMove(kind) {
        const input = root.querySelector('[data-field="safe-amount"]');
        const amount = Number(input && input.value);
        const sf = data.safe;
        if (!(amount > 0) || amount % 1 !== 0) { PX.toast(t('ui_tb_need_amount'), 'error'); if (input) input.focus(); return; }
        if (amount > sf.max) { PX.toast(t('ui_tb_safe_note', { max: money(sf.max) }), 'error'); return; }
        if (busy) return;
        busy = true;
        const account = sf.accounts.includes(safeAccount) ? safeAccount : sf.accounts[0];
        const result = await PX.post('office:safe', { action: kind, amount, account });
        busy = false;
        if (result.ok && result.data) data = result.data;
        render();
        PX.toast(result.ok
            ? t(kind === 'deposit' ? 'ui_tb_deposited' : 'ui_tb_withdrawn', { amount: money(amount), account: t(`account_${account}`) })
            : (result.message || t('err_internal')), result.ok ? 'ok' : 'error');
    }

    root.addEventListener('click', (event) => {
        const btn = event.target.closest('[data-act]');
        if (!btn || btn.disabled || !data) return;
        btnAccount = btn.dataset.account || null;
        run(btn.dataset.act);
    });

    // the keyboard's F1 to F6 press the key in the same place; the browser never sees them (F5 would reload)
    document.addEventListener('keydown', (event) => {
        if (!data || root.hidden) return;
        const m = /^F([1-6])$/.exec(event.key);
        if (!m) return;
        event.preventDefault();
        if (document.getElementById('modal').hidden === false) return;
        const key = keymap[Number(m[1]) - 1];
        if (!key || key.off) return;
        const hw = root.querySelectorAll('.hwkey')[Number(m[1]) - 1];
        if (hw) { hw.classList.add('pressed'); setTimeout(() => hw.classList.remove('pressed'), 140); }
        run(key.act);
    });

    let clock = 0;
    return {
        open(payload) {
            data = payload;
            confirming = false;
            busy = false;
            render();
            clearInterval(clock);
            clock = setInterval(tickClock, 10000);
        },
        close() {
            clearInterval(clock);
            data = null;
            keymap = [];
            root.innerHTML = '';
        },
    };
})();
