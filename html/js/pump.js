// pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
// The dispenser: the brand's steel cabinet with the segment LCD, a lamp for each start condition and its own
// payment head. Counters run locally for show; the quote and the receipt from the server are what count.

window.PxPump = (() => {
    const root = document.getElementById('pump');
    const { t, esc, money, price, num } = PX;

    let q = null;           // the quote from the server
    let mode = 'amount';
    let amount = '';
    let account = 'cash';
    let phase = 'select';   // select, starting, filling, stopping, receipt
    let session = null;
    let started = 0;
    let frame = 0;
    let lcd = {};
    let delivered = 0;
    let endMessage = '';

    const roundMoney = (value) => {
        const m = 10 ** PX.cfg.decimals;
        return Math.round(value * m + 1e-9) / m;
    };
    const floorLiters = (value) => Math.floor(value * 100 + 1e-7) / 100;
    const n = (value) => `<span class="num">${esc(value)}</span>`;
    // Config.Pump.ui: the compact pump in a corner by default, the full dispenser on request
    const isCompact = () => !!q && q.ui !== 'full';
    const CHIPS = [10, 25, 50, 100];

    // Everything the screen says before Start comes from here, so the lamps, the message, the LCD and the
    // Start key can never disagree. A tank with less room than the minimum is full, never a tiny quote.
    function evaluate() {
        const space = Math.max(0, floorLiters(q.tankSpace));
        const unlimited = q.stock === undefined || q.stock === null;
        const stock = unlimited ? Infinity : Math.max(0, floorLiters(q.stock));
        const balance = q.balances[account] ?? 0;
        const typed = Number(amount) || 0;
        const wanted = mode === 'amount' ? floorLiters(typed / q.price) : space;

        const noCar = !!q.canOnly;
        const full = !noCar && space < q.minLiters;
        const empty = !full && stock < q.minLiters;
        const litres = full || empty ? 0 : floorLiters(Math.max(0, Math.min(wanted, space, stock)));
        const cost = roundMoney(litres * q.price);
        const noAmount = mode === 'amount' && typed <= 0;
        const tooSmall = !full && !empty && !noAmount && litres < q.minLiters;
        const capTank = !full && !empty && mode === 'amount' && wanted > space && space <= stock;
        const capStock = !full && !empty && !noAmount && wanted > stock && stock < space;
        const short = !full && !empty && cost > balance;

        const conds = [
            { key: 'engine', state: 'ok', value: t('ui_pp_v_ok'), word: true },
            { key: 'vehicle', state: noCar ? 'bad' : 'ok', value: noCar ? t('ui_pp_v_none') : (q.vehicle || t('ui_pp_vehicle')).toUpperCase(), word: true },
            { key: 'space', state: full ? 'bad' : capTank ? 'warn' : 'ok', value: full ? t('ui_pp_v_full') : `${num(space, 2)} ${PX.unitL()}`, word: full },
            { key: 'stock', state: empty ? 'bad' : capStock ? 'warn' : 'ok', value: unlimited ? t('ui_pp_v_ok') : PX.litersShort(stock), word: unlimited },
            { key: 'pay', state: short ? 'bad' : 'ok', value: short ? `−${PX.moneyShort(cost - balance)}` : PX.moneyShort(balance) },
        ];
        const blockedBy = conds.find((c) => c.state === 'bad') || null;
        return {
            space, stock, unlimited, balance, typed, wanted, litres, cost, full, empty, noAmount, tooSmall, capTank, capStock, short,
            conds, blockedBy, passed: conds.filter((c) => c.state !== 'bad').length,
            canStart: phase === 'select' && !blockedBy && !noAmount && !tooSmall && litres >= q.minLiters,
        };
    }

    function message(e) {
        const box = (kind, title, sub = '') => `<div class="pay-msg ${kind}"><b>${esc(title)}</b>${sub ? `<span>${sub}</span>` : ''}</div>`;
        if (phase === 'starting') return box('', t('ui_pp_authorising'));
        if (phase === 'filling') return box('ok', t('ui_pp_filling_title'), esc(t('ui_pp_filling', { liters: num(session.reserved, 2), charged: money(session.charged) })));
        if (phase === 'stopping') return box('', t('ui_pp_stopping'));
        if (phase === 'receipt') return box('ok', endMessage);
        if (q.canOnly) return box('bad', t('ui_pp_no_car'), esc(t('ui_pp_no_car_why')));
        if (e.full) return box('bad', t('ui_pp_tank_full'), esc(`${t('ui_pp_interlock')}: ${t('ui_pp_full_why')}`));
        if (e.empty) return box('bad', t('ui_pp_no_stock'), esc(`${t('ui_pp_interlock')}: ${t('ui_pp_no_stock_why')}`));
        if (e.short) return box('bad', t('ui_pp_short_title'), esc(t('ui_pp_short_why', { amount: money(e.cost - e.balance), account: t(`account_${account}`) })));
        if (e.noAmount) return box('', t('ui_pp_enter_amount'), esc(t('ui_pp_enter_amount_why')));
        if (e.tooSmall) return box('', t('ui_pp_too_small'), esc(t('ui_pp_too_small_why', { liters: num(q.minLiters, 0) })));
        if (e.capTank) return box('warn', t('ui_pp_capped'), esc(t('ui_pp_capped_why', { liters: `${num(e.litres, 2)} ${PX.unitL()}`, amount: money(e.typed) })));
        if (e.capStock) return box('warn', t('ui_pp_stock_capped'), esc(t('ui_pp_stock_capped_why', { liters: `${num(e.stock, 0)} ${PX.unitL()}` })));
        return box('ok', t('ui_pp_ready_title'), esc(t('ui_pp_ready', { liters: num(e.litres, 2), cost: money(e.cost) })));
    }

    function lcdShow(total, litres, unit) {
        PX.segSet(lcd.total, total.toFixed(2));
        PX.segSet(lcd.liters, litres.toFixed(2));
        if (lcd.price) PX.segSet(lcd.price, unit.toFixed(2));
    }

    function promoDecal() {
        if (!q.promo && !(q.loyaltyPct > 0)) return '';
        const loyal = !q.promo;
        const off = loyal ? `−${num(q.loyaltyPct, 0)}%` : q.promo.kind === 'percent' ? `−${num(q.promo.value, 0)}%` : t('ui_pp_special');
        return `
            <div class="promo-decal" role="note">
                <span class="tag acc">${esc(loyal ? t('ui_pp_regular') : t('ui_pp_promo'))}</span>
                <span class="promo-name">${esc(loyal ? t('ui_pp_regular_note') : q.promo.name)}</span>
                <span class="promo-was">${esc(t('ui_pp_was'))} ${n(price(q.base))}</span>
                <b class="num">${esc(off)}</b>
            </div>`;
    }

    // The compact pump: a third of the screen in the bottom corner, so the car stays in view. It keeps what a
    // fill needs: the sale and litres, the mode, the amount, how to pay, Start or Stop, and why Start is off.
    function compactShell() {
        const b = PX.applyBrand(root, q.station.brand);
        root.innerHTML = `
            <div class="cpump">
                <header class="cp-head">
                    ${PX.wordmark(q.station.brand, 'mini')}
                    <div class="cp-id"><b dir="ltr" title="${esc(q.station.label || b.name)}">${esc(q.station.label || b.name)}</b>
                        <span>${n(`${price(q.price)}${PX.perL()}`)}${q.promo ? ` · <span class="cp-promo">${esc(q.promo.name)}</span>` : ''}</span></div>
                    <button type="button" class="crown-x help" data-act="help" aria-label="${esc(t('ui_pp_help'))}">?</button>
                    <button type="button" class="crown-x" data-act="close" aria-label="${esc(t('ui_close'))}">${PX.ICONS.close}</button>
                </header>
                <div class="lcd-frame cp-lcd">
                    <div class="lcd" dir="ltr">
                        <div class="lrow big"><span>${esc(t('ui_pp_total'))}</span><em>${esc(PX.cfg.currency)}</em><div class="seg7" data-lcd="total"></div></div>
                        <div class="lrow"><span>${esc(t('ui_pp_liters'))}</span><em>${esc(PX.unitL())}</em><div class="seg7" data-lcd="liters"></div></div>
                    </div>
                </div>
                <div class="cp-veh" data-cveh></div>
                <div class="cp-msg" data-cmsg></div>
                <div class="cp-controls" data-cctl></div>
                <div class="pump-hint" data-hint hidden></div>
            </div>`;
        lcd = {
            total: root.querySelector('[data-lcd="total"]'),
            liters: root.querySelector('[data-lcd="liters"]'),
            price: null,
        };
        PX.segBuild(lcd.total, 7);
        PX.segBuild(lcd.liters, 6);
        lcdShow(0, 0, q.price);
    }

    function compactVehicle(e) {
        const box = root.querySelector('[data-cveh]');
        if (!box) return;
        box.hidden = !!q.canOnly;
        if (q.canOnly) return;
        const size = q.tankSize || 100;
        const going = phase === 'filling' || phase === 'stopping' || phase === 'receipt';
        const levelPct = Math.max(0, Math.min(100, (q.level / size) * 100));
        const addPct = Math.max(0, Math.min(100 - levelPct, ((going ? delivered : e.litres) / size) * 100));
        box.innerHTML = `
            <span class="cap" title="${esc(q.vehicle || '')}">${esc(q.vehicle || t('ui_pp_vehicle'))}</span>
            <b class="num">${esc(num(q.level, 1))} / ${esc(num(size, 0))} ${esc(PX.unitL())}</b>
            <div class="vc-bar ${e.full && !going ? 'full' : ''}"><i style="width:${levelPct}%"></i><em style="width:${addPct}%"></em></div>`;
    }

    function compactPanel(e) {
        const locked = phase !== 'select';
        compactVehicle(e);
        root.querySelector('[data-cmsg]').innerHTML = message(e);

        let go;
        if (phase === 'filling' || phase === 'stopping') {
            go = `<button type="button" class="go stop" data-act="stop" ${phase === 'stopping' ? 'disabled' : ''}>${esc(phase === 'stopping' ? t('ui_pp_stopping') : t('ui_pp_stop'))}</button>`;
        } else if (phase === 'receipt') {
            go = `<button type="button" class="go done" data-act="close">${esc(t('ui_pp_done'))}</button>`;
        } else if (q.canOnly) {
            go = `<button type="button" class="go off" disabled>${esc(t('ui_pp_no_car'))}</button>`;
        } else if (e.blockedBy && (e.full || e.empty)) {
            go = `<button type="button" class="go off" disabled>${esc(e.full ? t('ui_pp_tank_full') : t('ui_pp_no_stock'))}</button>`;
        } else {
            go = `<button type="button" class="go" data-act="start" ${e.canStart ? '' : 'disabled'}>${esc(phase === 'starting' ? t('ui_working') : t('ui_pp_start'))}${e.canStart ? ` ${n(money(e.cost))}` : ''}</button>`;
        }
        const why = phase === 'select' && e.blockedBy && !q.canOnly
            ? `<p class="why">${esc(t('ui_pp_blocked_by'))} <b>${esc(t(`ui_pp_cond_${e.blockedBy.key}`))}</b></p>` : '';
        const amountOff = locked || q.canOnly || mode !== 'amount';
        const accounts = `<div class="seg">${q.accounts.map((name) => `
                <button type="button" class="${account === name ? 'on' : ''}" aria-pressed="${account === name}" data-act="account" data-account="${esc(name)}" ${locked ? 'disabled' : ''}>
                    ${esc(t(`account_${name}`))} <span class="seg-sub">${PX.moneyFig(q.balances[name] ?? 0)}</span></button>`).join('')}</div>`;
        if (q.canOnly) {
            root.querySelector('[data-cctl]').innerHTML = `${accounts}${q.jerry ? `<div class="cp-can">${canKey(locked)}</div>` : ''}`;
            return;
        }

        root.querySelector('[data-cctl]').innerHTML = `
            <div class="seg">
                <button type="button" class="${mode === 'amount' ? 'on' : ''}" aria-pressed="${mode === 'amount'}" data-act="mode" data-mode="amount" ${locked || q.canOnly ? 'disabled' : ''}>${esc(t('ui_pp_by_amount'))}</button>
                <button type="button" class="${mode === 'full' ? 'on' : ''}" aria-pressed="${mode === 'full'}" data-act="mode" data-mode="full" ${locked || q.canOnly ? 'disabled' : ''}>${esc(t('ui_pp_fill_tank'))}</button>
            </div>
            <div class="cp-amount">
                <b class="cp-typed num ${amountOff ? 'off' : ''}">${mode === 'amount' ? esc(`${PX.cfg.currency}${amount || '0'}`) : esc(t('ui_pp_fill_tank'))}</b>
                <div class="chips">${CHIPS.map((v) => `<button type="button" class="chip num ${Number(amount) === v && mode === 'amount' ? 'on' : ''}" data-act="chip" data-amount="${v}" ${amountOff ? 'disabled' : ''}>${esc(money(v))}</button>`).join('')}
                    <button type="button" class="chip" data-act="key" data-key="C" ${amountOff || !amount ? 'disabled' : ''}>${esc(t('ui_pp_clear'))}</button></div>
            </div>
            ${accounts}
            ${go}
            ${why}
            ${q.jerry ? `<div class="cp-can">${canKey(locked)}</div>` : ''}`;
    }

    function compactReceipt(r) {
        const line = (label, value) => `<div class="kv"><span>${esc(label)}</span><b class="num">${esc(value)}</b></div>`;
        root.querySelector('[data-cmsg]').innerHTML = `
            <div class="pay-msg ok cp-receipt"><b>${esc(t('ui_pp_paid_title'))}</b>
                ${line(t('ui_rc_fuel'), PX.liters(r.liters, 2))}
                ${line(t('ui_rc_total'), money(r.total))}
                ${r.refund > 0 ? line(t('ui_rc_refund'), money(r.refund)) : ''}
            </div>`;
    }

    function shell() {
        if (isCompact()) return compactShell();
        const b = PX.applyBrand(root, q.station.brand);
        root.innerHTML = `
            <div class="disp">
                <div class="disp-crown">
                    ${PX.wordmark(q.station.brand)}
                    <div class="disp-id"><small>${esc(t('ui_pp_pump'))}</small><b dir="ltr" title="${esc(q.station.label || b.name)}">${esc(q.station.label || b.name)}</b></div>
                    <button type="button" class="crown-x help" data-act="help" aria-label="${esc(t('ui_pp_help'))}">?</button>
                    <button type="button" class="crown-x" data-act="close" aria-label="${esc(t('ui_close'))}">${PX.ICONS.close}</button>
                </div>
                <div class="disp-body">
                    <section class="disp-left">
                        <div class="lcd-frame">
                            <div class="lcd" dir="ltr">
                                <div class="ann" data-flags></div>
                                <div class="lrow big"><span>${esc(t('ui_pp_total'))}</span><em>${esc(PX.cfg.currency)}</em><div class="seg7" data-lcd="total"></div></div>
                                <div class="lrow"><span>${esc(t('ui_pp_liters'))}</span><em>${esc(PX.unitL())}</em><div class="seg7" data-lcd="liters"></div></div>
                                <div class="lrow small"><span>${esc(t('ui_pp_price'))}</span><em>${esc(PX.cfg.currency + PX.perL())}</em><div class="seg7" data-lcd="price"></div></div>
                            </div>
                        </div>
                        ${promoDecal()}
                        <div class="annun" data-annun></div>
                        <div class="vcard" data-vcard></div>
                        <div class="can-bay" data-can></div>
                    </section>
                    <section class="disp-right" data-right></section>
                </div>
                <div class="pump-hint" data-hint hidden></div>
            </div>`;

        lcd = {
            total: root.querySelector('[data-lcd="total"]'),
            liters: root.querySelector('[data-lcd="liters"]'),
            price: root.querySelector('[data-lcd="price"]'),
        };
        PX.segBuild(lcd.total, 7);
        PX.segBuild(lcd.liters, 6);
        PX.segBuild(lcd.price, 4);
        lcdShow(0, 0, q.price);
    }

    function flags(e) {
        const on = (cond, cls = 'on') => (cond ? cls : '');
        const list = [
            [t('ui_pp_flag_amount'), on(mode === 'amount')], [t('ui_pp_flag_full'), on(mode === 'full')],
            [t('ui_pp_flag_promo'), on(!!q.promo || q.loyaltyPct > 0)],
            [t('ui_pp_flag_run'), on(phase === 'filling' || phase === 'stopping', 'on run')],
            [t('ui_pp_flag_limit'), on(phase === 'select' && (e.capTank || e.capStock), 'on warn')],
            [t('ui_pp_flag_tankfull'), on(phase === 'select' && e.full, 'on alarm')],
        ];
        root.querySelector('[data-flags]').innerHTML = list.map(([label, cls]) => `<span class="${cls}">${esc(label)}</span>`).join('');
    }

    function annunciator(e) {
        const bad = !!e.blockedBy && phase === 'select';
        root.querySelector('[data-annun]').innerHTML = `
            <div class="annun-head"><span class="cap">${esc(t('ui_pp_cond_title'))}</span>
                <b class="${bad ? 'bad' : ''}"><span class="num">${e.passed}/5</span>${bad ? ` · ${esc(t('ui_pp_blocked'))}` : ''}</b></div>
            <div class="annun-grid">${e.conds.map((c) => `
                <div class="tile ${c.state}">
                    <div class="tile-top">${PX.lamp(c.state)}<span>${esc(t(`ui_pp_cond_${c.key}`))}</span></div>
                    ${c.state !== 'ok' ? `<b class="${c.word ? 'word' : 'num'}">${esc(c.value)}</b>` : ''}
                </div>`).join('')}</div>`;
    }

    function vehicleCard(e) {
        const size = q.tankSize || 100;
        const levelPct = Math.max(0, Math.min(100, (q.level / size) * 100));
        const going = phase === 'filling' || phase === 'stopping' || phase === 'receipt';
        const added = going ? delivered : e.litres;
        const addPct = Math.max(0, Math.min(100 - levelPct, (added / size) * 100));
        const rate = session ? session.flowRate : q.flowRate;
        const secs = rate > 0 ? Math.ceil(e.litres / rate) : 0;
        let foot;
        if (q.canOnly) {
            root.querySelector('[data-vcard]').innerHTML = `
                <div class="vc-head"><span class="cap">${esc(t('ui_pp_vehicle'))}</span><b>—</b></div>`;
            return;
        }
        if (going) {
            foot = `<span class="add num">+${esc(num(delivered, 2))} ${esc(PX.unitL())}</span><span class="num">${esc(num(session ? session.reserved : e.litres, 2))} ${esc(PX.unitL())} ${esc(t('ui_pp_reserved'))}</span>`;
        } else if (e.full) {
            foot = `<span class="neg">${esc(t('ui_pp_tank_full'))}</span><span>${esc(t('ui_pp_no_quote'))}</span>`;
        } else {
            foot = `<span class="add num">+${esc(num(e.litres, 2))} ${esc(PX.unitL())}</span>
                <span class="num">≈ ${Math.floor(secs / 60)}:${String(secs % 60).padStart(2, '0')}</span>`;
        }
        root.querySelector('[data-vcard]').innerHTML = `
            <div class="vc-head"><span class="cap">${esc(t('ui_pp_vehicle'))} · ${esc(q.vehicle || '—')}</span><b class="num">${esc(num(q.level, 1))} / ${esc(num(size, 0))} ${esc(PX.unitL())}</b></div>
            <div class="vc-bar ${e.full && !going ? 'full' : ''}"><i style="width:${levelPct}%"></i><em style="width:${addPct}%"></em></div>
            <div class="vc-foot">${foot}</div>`;
    }

    // buy a full jerry can, or top up the one being carried
    function canKey(locked) {
        const j = q.jerry;
        if (!j) return '';
        const full = j.has && j.fuel >= j.capacity - 0.5;
        const litres = j.has ? Math.max(0, j.capacity - j.fuel) : j.capacity;
        const cost = roundMoney(litres * q.price) + (j.has ? 0 : j.fee);
        const label = full ? t('ui_pp_can_full') : j.has ? t('ui_pp_can_refill') : t('ui_pp_can_buy');
        return `
            <button type="button" class="hw-btn can" data-act="can" ${locked || full ? 'disabled' : ''}>
                ${PX.ICONS.can}<span>${esc(t('ui_pp_can'))} · ${esc(label)}</span><small class="num">${full ? '' : esc(money(cost))}</small>
            </button>`;
    }

    function right(e) {
        const locked = phase !== 'select';
        const keys = ['1', '2', '3', '4', '5', '6', '7', '8', '9', 'C', '0', '⌫'];
        let go;
        if (phase === 'filling' || phase === 'stopping') {
            go = `<button type="button" class="go stop" data-act="stop" ${phase === 'stopping' ? 'disabled' : ''}>${esc(phase === 'stopping' ? t('ui_pp_stopping') : t('ui_pp_stop'))}</button>`;
        } else if (phase === 'receipt') {
            go = `<button type="button" class="go done" data-act="close">${esc(t('ui_pp_done'))}</button>`;
        } else if (q.canOnly) {
            go = `<button type="button" class="go" disabled>${esc(t('ui_pp_start'))}</button>`;
        } else if (e.blockedBy && (e.full || e.empty)) {
            go = `<button type="button" class="go off" disabled>${esc(e.full ? t('ui_pp_tank_full') : t('ui_pp_no_stock'))}</button>`;
        } else {
            go = `<button type="button" class="go" data-act="start" ${e.canStart ? '' : 'disabled'}>${esc(phase === 'starting' ? t('ui_working') : t('ui_pp_start'))}${e.canStart ? ` ${n(money(e.cost))}` : ''}</button>`;
        }
        const why = phase === 'select' && e.blockedBy && !q.canOnly
            ? `<p class="why">${esc(t('ui_pp_blocked_by'))} <b>${esc(t(`ui_pp_cond_${e.blockedBy.key}`))}</b></p>` : '';

        root.querySelector('[data-right]').innerHTML = `
            <div class="pay-head">${PX.wordmark(q.station.brand, 'mini')}<span class="pay-tag">${esc(t('ui_pp_pay_with'))}</span></div>
            <div class="payscreen">
                <div class="pay-row"><span class="cap">${esc(t('ui_pp_amount'))}</span>${mode === 'amount' ? `<b class="num">${esc(`${PX.cfg.currency}${amount || '0'}`)}</b>` : `<b class="word">${esc(t('ui_pp_fill_tank'))}</b>`}</div>
                ${message(e)}
            </div>
            <div class="modes">
                <button type="button" class="hw-btn ${mode === 'amount' ? 'lit' : ''}" data-act="mode" data-mode="amount" ${locked || q.canOnly ? 'disabled' : ''}><i></i><span>${esc(t('ui_pp_by_amount'))}</span></button>
                <button type="button" class="hw-btn ${mode === 'full' ? 'lit' : ''}" data-act="mode" data-mode="full" ${locked || q.canOnly ? 'disabled' : ''}><i></i><span>${esc(t('ui_pp_fill_tank'))}</span></button>
            </div>
            <div class="keypad" dir="ltr">
                ${keys.map((k) => `<button type="button" class="key ${k === 'C' || k === '⌫' ? 'fn' : ''}" data-act="key" data-key="${k}" ${locked || q.canOnly || mode !== 'amount' ? 'disabled' : ''}>${k === '⌫' ? PX.ICONS.backspace : k === 'C' ? esc(t('ui_pp_clear')) : k}</button>`).join('')}
            </div>
            <div class="modes">${q.accounts.map((name) => `
                <button type="button" class="hw-btn ${account === name ? 'lit' : ''}" data-act="account" data-account="${esc(name)}" ${locked ? 'disabled' : ''}>
                    <i></i><span>${esc(t(`account_${name}`))}</span><small>${PX.moneyFig(q.balances[name] ?? 0)}</small>
                </button>`).join('')}</div>
            ${go}
            ${why}
            <div class="printslot"><i></i><small>${esc(t('ui_rc_receipt'))}</small></div>
            <div class="paper" data-paper></div>`;
    }

    // How to fuel, for the first visit. It stays away once dismissed; the ? on the crown brings it back.
    const HINT_KEY = 'pixel-fuelco:pump-hint';
    function hintSeen() { try { return localStorage.getItem(HINT_KEY) === '1'; } catch (e) { return false; } }
    function showHint(force) {
        const box = root.querySelector('[data-hint]');
        if (!box) return;
        if (!force && hintSeen()) { box.hidden = true; return; }
        box.hidden = false;
        box.innerHTML = `
            <div class="hint-card" role="note">
                <b>${esc(t('ui_pp_hint_title'))}</b>
                <ol>${[1, 2, 3].map((i) => `<li><span class="num">${i}</span>${esc(t(`ui_pp_hint_${i}`))}</li>`).join('')}</ol>
                <button type="button" class="btn primary sm" data-act="hint-ok">${esc(t('ui_pp_hint_ok'))}</button>
            </div>`;
    }

    function panel() {
        const e = evaluate();
        if (isCompact()) {
            compactPanel(e);
            if (phase === 'select') lcdShow(e.full || e.empty ? 0 : e.cost, e.full || e.empty ? 0 : e.litres, q.price);
            return;
        }
        flags(e);
        annunciator(e);
        vehicleCard(e);
        right(e);
        const bay = root.querySelector('[data-can]');
        if (bay) bay.innerHTML = canKey(phase !== 'select');
        if (phase === 'select') lcdShow(e.full || e.empty ? 0 : e.cost, e.full || e.empty ? 0 : e.litres, q.price);
    }

    async function canAction(btn) {
        btn.disabled = true;
        const j = q.jerry;
        const result = await PX.post('pump:can', { action: j.has ? 'refill' : 'buy', account });
        if (result.ok) {
            q.balances[account] = (q.balances[account] ?? 0) - (result.charged || 0);
            j.has = true;
            j.fuel = j.capacity;
            PX.toast(t('ui_pp_can_done', { liters: num(result.liters, 1), cost: money(result.charged || 0) }), 'ok');
        } else {
            PX.toast(result.message || t('err_internal'), 'error');
        }
        panel();
    }

    let lastPaint = 0;
    function tick(stamp) {
        if (phase !== 'filling' && phase !== 'stopping') return;
        const elapsed = (performance.now() - started) / 1000;
        delivered = Math.min(session.reserved, elapsed * session.flowRate);
        lcdShow(delivered * session.unitPrice, delivered, session.unitPrice);
        // the vehicle bar does not need every frame
        if (!lastPaint || stamp - lastPaint > 250) { lastPaint = stamp; (isCompact() ? compactVehicle : vehicleCard)(evaluate()); }
        frame = requestAnimationFrame(tick);
    }

    async function start() {
        if (phase !== 'select' || !evaluate().canStart) return;
        phase = 'starting';
        panel();

        const result = await PX.post('pump:start', { mode, amount: Number(amount) || 0, account });
        if (!result.ok) {
            phase = 'select';
            panel();
            PX.toast(result.message || t('err_internal'), 'error');
            return;
        }

        session = result.session;
        started = performance.now();
        delivered = 0;
        phase = 'filling';
        panel();
        root.querySelector('.disp, .cpump').classList.add('running');
        frame = requestAnimationFrame(tick);
    }

    function stop() {
        if (phase !== 'filling') return;
        phase = 'stopping';
        panel();
        PX.post('pump:stop');
    }

    function receipt(r) {
        cancelAnimationFrame(frame);
        phase = 'receipt';
        delivered = r.liters;
        endMessage = t(`ui_pp_end_${r.reason}`) !== `ui_pp_end_${r.reason}` ? t(`ui_pp_end_${r.reason}`) : t('ui_pp_end_stopped');
        root.querySelector('.disp, .cpump').classList.remove('running');
        // the tank now holds what went in
        q.level = Math.min(q.tankSize || 100, (q.level || 0) + (r.liters || 0));
        delivered = 0;
        panel();
        lcdShow(r.total, r.liters, r.unitPrice);
        if (isCompact()) return compactReceipt(r);

        const line = (label, value, cls = '') => `<div class="rc-line ${cls}"><span>${esc(label)}</span><b class="num">${esc(value)}</b></div>`;
        const paper = root.querySelector('[data-paper]');
        paper.innerHTML = `
            <div class="rc">
                <div class="rc-brand" dir="ltr">${esc(PX.brand(q.station.brand).name)}</div>
                <div class="rc-center" dir="ltr">${esc(r.stationLabel || q.station.label)}</div>
                <div class="rc-cut"></div>
                ${line(t('ui_rc_receipt'), `#${String(r.id).slice(-8).toUpperCase()}`)}
                ${line(t('ui_rc_date'), PX.dateTime(r.at))}
                <div class="rc-cut"></div>
                ${line(t('ui_rc_fuel'), PX.liters(r.liters, 2))}
                ${line(t('ui_rc_unit'), `${price(r.unitPrice)}${PX.perL()}`)}
                ${r.promoName ? line(`${t('ui_rc_promo')} · ${r.promoName}`, `−${price(r.discount)}${PX.perL()}`, 'promo') : ''}
                ${r.loyaltyPct > 0 ? line(t('ui_pp_regular'), `−${num(r.loyaltyPct, 0)}%`, 'promo') : ''}
                <div class="rc-cut"></div>
                ${line(t('ui_rc_total'), money(r.total), 'total')}
                ${line(t('ui_rc_paid', { account: t(`account_${r.account}`) }), money(r.charged))}
                ${r.refund > 0 ? line(t('ui_rc_refund'), money(r.refund)) : ''}
                <div class="rc-cut"></div>
                <div class="rc-center rc-small">${esc(t('ui_rc_thanks'))}</div>
                <div class="rc-barcode" aria-hidden="true"></div>
            </div>
            <button type="button" class="btn primary block" data-act="close">${esc(t('ui_pp_take_receipt'))}</button>`;
        root.querySelector('.disp').classList.add('printed');
    }

    root.addEventListener('click', (event) => {
        const btn = event.target.closest('[data-act]');
        if (!btn || btn.disabled || !q) return;
        const act = btn.dataset.act;

        if (act === 'close') {
            PX.post('close');
        } else if (act === 'mode') {
            mode = btn.dataset.mode;
            panel();
        } else if (act === 'account') {
            account = btn.dataset.account;
            panel();
        } else if (act === 'chip') {
            amount = String(Number(btn.dataset.amount) || '');
            panel();
        } else if (act === 'key') {
            const key = btn.dataset.key;
            if (key === 'C') amount = '';
            else if (key === '⌫') amount = amount.slice(0, -1);
            else if (amount.length < 6) amount = (amount + key).replace(/^0+/, '');
            panel();
        } else if (act === 'help') {
            const box = root.querySelector('[data-hint]');
            if (box && !box.hidden) box.hidden = true;
            else showHint(true);
        } else if (act === 'hint-ok') {
            try { localStorage.setItem(HINT_KEY, '1'); } catch (e) { /* private storage: the hint just comes back next time */ }
            root.querySelector('[data-hint]').hidden = true;
        } else if (act === 'can') {
            canAction(btn);
        } else if (act === 'start') {
            start();
        } else if (act === 'stop') {
            stop();
        }
    });

    // typing numbers works too
    document.addEventListener('keydown', (event) => {
        if (!q || root.hidden || phase !== 'select' || mode !== 'amount') return;
        if (/^[0-9]$/.test(event.key) && amount.length < 6) amount = (amount + event.key).replace(/^0+/, '');
        else if (event.key === 'Backspace') amount = amount.slice(0, -1);
        else if (event.key === 'Enter') return start();
        else return;
        panel();
    });

    return {
        open(data) {
            q = data;
            mode = 'amount';
            amount = '';
            account = q.accounts.includes(q.defaultAccount) ? q.defaultAccount : q.accounts[0];
            phase = 'select';
            session = null;
            delivered = 0;
            // the compact pump sits in a corner over the game, without dimming it
            document.getElementById('stage').classList.toggle('corner', isCompact());
            shell();
            panel();
            showHint(false);
        },
        message(action, data) {
            if (action === 'pump:receipt') receipt(data);
        },
        close() {
            cancelAnimationFrame(frame);
            q = null;
            root.innerHTML = '';
            document.getElementById('stage').classList.remove('corner');
        },
    };
})();
