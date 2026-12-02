// pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
// The management tablet: a rugged field unit in the station's brand. It shows what the server sent and asks
// the server to act; every limit here is checked again on the other side.

window.PxTablet = (() => {
    const root = document.getElementById('tablet');
    const { t, esc, money, price, liters, num } = PX;
    const TABS = ['overview', 'stock', 'promos', 'upgrades', 'operations', 'staff'];
    const PERMS = ['setPrice', 'orderStock', 'deliver', 'managePromos', 'upgrade', 'withdraw', 'manageStaff', 'viewReports', 'transfer', 'sell'];
    const RANK = { owner: 3, manager: 2, employee: 1 };

    let d = null;
    let tab = 'overview';
    let offset = 0;
    let ticker = 0;
    let pendingRender = false;
    let loading = false;
    let loadError = null;

    // what the user is in the middle of, kept across refreshes
    let ui = freshUi();

    function freshUi() {
        return {
            order: '',
            creating: false, promo: freshPromo(), preview: null, previewBusy: false,
            hiring: false,
            showAllActivity: false,
            safeAccount: 'cash',
            orderMode: null,
        };
    }

    function freshPromo() {
        return { name: '', kind: 'percent', value: '', start: 'now', startAt: '', hours: 24, endAt: '', maxUses: '' };
    }

    const now = () => Math.floor(Date.now() / 1000) + offset;
    const can = (perm) => !!(d && d.perms && d.perms[perm]);
    const n = (value) => `<span class="num">${esc(value)}</span>`;
    const hint = (text) => `<span class="hint" data-tip="${esc(text)}" tabindex="0">i</span>`;
    const chev = `<span class="chev">${PX.ICONS.chevron}</span>`;

    async function act(action, payload, okMessage, btn) {
        if (btn) btn.classList.add('loading');
        const result = await PX.post('tablet:action', { action, payload: payload || {} });
        if (btn && btn.isConnected) btn.classList.remove('loading');
        if (!result.ok) PX.toast(result.message || t('err_internal'), 'error');
        else if (okMessage) PX.toast(okMessage, 'ok');
        return result;
    }

    function card(title, body, opts = {}) {
        const head = title
            ? `<header class="panel-head"><h3>${esc(title)}${opts.hint ? ` ${hint(opts.hint)}` : ''}</h3>${opts.tools ? `<div class="panel-tools">${opts.tools}</div>` : ''}</header>`
            : '';
        return `<section class="panel ${opts.cls || ''}">${head}<div class="panel-body">${body}</div></section>`;
    }

    const pageTools = (start, end = '') => (start || end ? `<div class="page-tools"><div>${start}</div><div class="page-tools-end">${end}</div></div>` : '');

    const lowAt = () => (d && d.lowAlarm) || 0.2;
    const fillShare = () => Math.max(0, Math.min(1, d.stock / (d.station.capacity || 1)));

    // B's alarm logic: a tank under the low level raises an alarm, red when nothing is on order
    function alarms() {
        const out = [];
        const share = fillShare();
        if (share < lowAt()) {
            out.push({
                level: d.pending > 0 ? 'warn' : 'bad',
                title: t('ui_tb_alarm_low'),
                msg: t('ui_tb_alarm_low_msg', { pct: `${Math.round(share * 100)}%`, limit: `${Math.round(lowAt() * 100)}%` })
                    + (d.pending > 0 ? ` · ${t('ui_tb_on_order_l', { liters: liters(d.pending) })}` : ''),
            });
        }
        for (const o of d.orders || []) {
            if (o.status === 'awaiting') out.push({ level: 'warn', title: t('ui_tb_status_awaiting'), msg: t('ui_tb_alarm_awaiting', { id: o.id }) });
        }
        return out;
    }

    // the tank as it is drawn on the stock tab: a vertical vessel with its low marks
    function tankSvg(w = 120, h = 220) {
        const share = fillShare();
        const pend = Math.max(0, Math.min(1 - share, d.pending / (d.station.capacity || 1)));
        const low = share < lowAt();
        const top = 10;
        const body = h - 20;
        const y = (p) => top + body * (1 - p);
        // the low marks are lines here; the Overview names them, and the title says where they are
        const mark = (p, label) => `<line x1="${w - 52}" x2="${w - 38}" y1="${y(p)}" y2="${y(p)}" class="mk"><title>${esc(label)}</title></line>`;
        return `<svg class="vessel" viewBox="0 0 ${w} ${h}" role="img" aria-label="${Math.round(share * 100)}%">
            <rect x="6" y="${top}" width="${w - 52}" height="${body}" class="shell"/>
            <rect x="7" y="${y(share + pend)}" width="${w - 54}" height="${body * pend}" class="pend"/>
            <rect x="7" y="${y(share)}" width="${w - 54}" height="${body * share}" class="${low ? 'fill low' : 'fill'}"/>
            ${mark(lowAt(), `${t('ui_tb_mark_low')} ${Math.round(lowAt() * 100)}%`)}${mark(lowAt() / 2, `${t('ui_tb_mark_vlow')} ${Math.round((lowAt() / 2) * 100)}%`)}
        </svg>`;
    }

    // the process diagram: supply, inlet, tank with its alarm levels and the forecourt, all from live data
    function mimic() {
        const A = 'var(--accent)';
        const share = fillShare();
        const cap = d.station.capacity || 1;
        const pend = Math.max(0, Math.min(1 - share, d.pending / cap));
        const low = share < lowAt();
        const top = 64;
        const h = 196;
        const tx = 300;
        const y = (p) => top + h * (1 - p);
        const open = (d.orders || []).filter((o) => ['pending', 'awaiting', 'in_transit'].includes(o.status));
        const next = open.slice().sort((a, b) => (a.status === 'awaiting') - (b.status === 'awaiting') || (a.dueAt || 9e12) - (b.dueAt || 9e12))[0];
        const fc = d.forecourt || { active: 0, reserved: 0 };
        const running = fc.active > 0;
        const today = d.stats && d.stats.today;
        // the low label sits above its line and the very low one below, so the two never touch
        const mark = (p, label, below) => `<line x1="${tx - 24}" x2="${tx}" y1="${y(p)}" y2="${y(p)}" stroke="#8a919a" stroke-width="1.5"/>
            <text x="${tx - 32}" y="${y(p) + (below ? 20 : -6)}" class="t-s" fill="#a3aab2" text-anchor="end">${label}</text>`;

        let supply = `<text x="12" y="112" class="t-s" fill="#a3aab2">${esc(t('ui_tb_supply').toUpperCase())}</text>`;
        if (next) {
            // a direct order counts down; a tanker run says where it is
            const due = next.status === 'pending' && next.dueAt
                ? `<tspan data-due="${next.dueAt}">${PX.countdown(next.dueAt - now())}</tspan>`
                : esc(t(`ui_tb_status_${next.status}`).toUpperCase());
            supply += `<text x="12" y="144" class="t-m" fill="${A}">+${esc(PX.litersShort(next.liters))}</text>
                <text x="12" y="172" class="t-s" fill="#a3aab2">${due}</text>`;
        } else {
            supply += `<text x="12" y="144" class="t-s" fill="#6a717a">${esc(t('ui_tb_no_orders_short').toUpperCase())}</text>`;
        }

        const dispensers = [0, 1, 2].map((i) => {
            const x = 668 + i * 70;
            const lit = i < fc.active;
            return `<line x1="${x + 24}" y1="132" x2="${x + 24}" y2="150" stroke="${lit ? A : '#3b4149'}" stroke-width="3" class="${lit ? 'flow' : ''}"/>
                <rect x="${x}" y="150" width="48" height="74" fill="#0e1013" stroke="${lit ? A : '#4c535b'}" stroke-width="2"/>
                <rect x="${x + 8}" y="160" width="32" height="16" fill="${lit ? A : '#1b1e23'}"/>
                <circle cx="${x + 24}" cy="202" r="5" fill="${lit ? '#3fe06a' : '#4c535b'}"/>`;
        }).join('');

        return `<svg class="mimic-svg" viewBox="0 0 900 300" preserveAspectRatio="xMidYMid meet" dir="ltr" style="direction: ltr">
            <defs><pattern id="px-hatch" width="8" height="8" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><rect width="3" height="8" fill="${A}" opacity="0.45"/></pattern></defs>
            <g transform="translate(12 24)" fill="none" stroke="${next ? '#6a717a' : '#3b4149'}" stroke-width="2">
                <rect width="118" height="40" rx="20"/><rect x="122" y="6" width="38" height="34"/>
                <circle cx="28" cy="48" r="8"/><circle cx="92" cy="48" r="8"/><circle cx="142" cy="48" r="8"/>
            </g>
            ${supply}
            <polyline points="176,44 ${tx + 50},44 ${tx + 50},52" fill="none" stroke="${next ? A : '#3b4149'}" stroke-width="3" stroke-dasharray="8 6"/>
            <g transform="translate(${tx + 50} 58)"><polygon points="-10,-8 10,8 10,-8 -10,8" fill="none" stroke="#8a919a" stroke-width="2"/></g>
            ${next && next.status !== 'awaiting' ? `<text x="${tx + 76}" y="64" class="t-s" fill="#a3aab2">${esc(t('ui_tb_inbound').toUpperCase())}</text>` : ''}
            <rect x="${tx}" y="${top}" width="100" height="${h}" fill="#0e1013" stroke="#4c535b" stroke-width="2"/>
            <rect x="${tx + 1}" y="${y(share + pend)}" width="98" height="${h * pend}" fill="url(#px-hatch)"/>
            <rect x="${tx + 1}" y="${y(share)}" width="98" height="${h * share}" fill="${low ? '#ff4136' : A}"/>
            ${mark(lowAt(), `${esc(t('ui_tb_mark_low'))} ⁦${Math.round(lowAt() * 100)}%⁩`)}${mark(lowAt() / 2, `${esc(t('ui_tb_mark_vlow'))} ⁦${Math.round((lowAt() / 2) * 100)}%⁩`, true)}
            <text x="${tx}" y="${top + h + 28}" class="t-m" fill="#f1f2f4">${esc(t('ui_tb_tank').toUpperCase())}</text>
            <polyline points="${tx + 100},${top + h - 16} 600,${top + h - 16} 600,132 880,132" fill="none" stroke="#3b4149" stroke-width="3"/>
            ${running ? `<polyline points="${tx + 100},${top + h - 16} 600,${top + h - 16} 600,132 ${668 + Math.min(fc.active, 3) * 70 - 46},132" fill="none" stroke="${A}" stroke-width="3" class="flow"/>` : ''}
            ${dispensers}
            <text x="668" y="252" class="t-m" fill="#f1f2f4">${esc(t('ui_tb_forecourt').toUpperCase())}</text>
            <text x="668" y="276" class="t-s" fill="${running ? '#3fe06a' : '#8a919a'}">${esc((running ? t('ui_tb_filling_n', { count: fc.active, liters: liters(fc.reserved, 1) }) : t('ui_tb_idle')).toUpperCase())}</text>
        </svg>`;
    }

    function chart() {
        const series = d.series || [];
        if (!series.some((s) => s.revenue !== 0)) {
            const action = can('managePromos') ? `<button type="button" class="btn sm" data-act="go-promo">${esc(t('ui_tb_go_promo'))}</button>` : '';
            return PX.state('empty', t('ui_tb_no_sales'), t('ui_tb_no_sales_sub'), action);
        }
        const max = Math.max(1, ...series.map((s) => Math.max(s.revenue, Math.abs(s.profit))));
        const w = 440;
        const h = 120;
        const base = 104;
        const slot = w / series.length;
        let bars = '';
        const days = [];
        series.forEach((s, i) => {
            const bw = slot * 0.26;
            const x = i * slot + (slot - bw * 2 - 4) / 2;
            const rh = Math.max(1, (s.revenue / max) * 96);
            const ph = Math.max(1, (Math.abs(s.profit) / max) * 96);
            days.push(new Date(`${s.day}T12:00:00`).toLocaleDateString(PX.cfg.lang === 'ar' ? 'ar-EG-u-nu-latn' : 'en-GB', { weekday: 'short' }));
            bars += `<rect class="bar-a" x="${x}" y="${base - rh}" width="${bw}" height="${rh}"><title>${esc(t('ui_tb_revenue'))} ${esc(money(s.revenue))}</title></rect>`;
            bars += `<rect class="bar-b ${s.profit < 0 ? 'neg' : ''}" x="${x + bw + 4}" y="${s.profit < 0 ? base : base - ph}" width="${bw}" height="${ph}"><title>${esc(t('ui_tb_profit'))} ${esc(money(s.profit))}</title></rect>`;
        });
        // bars stretch to the panel; the day names stay real text so they never squash
        return `<div class="chart-wrap" dir="ltr">
            <svg class="chart" viewBox="0 0 ${w} ${h}" preserveAspectRatio="none"><line x1="0" x2="${w}" y1="${base}" y2="${base}"/>${bars}</svg>
            <div class="chart-days">${days.map((day) => `<span>${esc(day)}</span>`).join('')}</div>
        </div>`;
    }

    const legend = () => `<div class="legend"><span class="k-a">${esc(t('ui_tb_revenue'))}</span><span class="k-b">${esc(t('ui_tb_profit'))}</span></div>`;

    function activityList(rows, limit) {
        if (!rows || !rows.length) return PX.state('empty', t('ui_tb_no_activity'));
        return `<table class="journal"><tbody>${rows.slice(0, limit).map((r) => {
            const detail = r.liters ? n(liters(r.liters, 1)) : `<bdi>${esc(r.note || r.actor || '')}</bdi>`;
            return `<tr>
                <td class="j-time"><time class="num" title="${esc(PX.dateTime(r.at))}">${esc(PX.shortTime(r.at))}</time></td>
                <td class="j-type">${esc(t(`act_${r.type}`))}</td>
                <td class="j-detail">${detail}</td>
                <td class="j-amt">${r.amount ? `<b class="num ${r.amount < 0 ? 'neg' : ''}">${esc(money(r.amount))}</b>` : ''}</td>
            </tr>`;
        }).join('')}</tbody></table>`;
    }

    // value is text; html (already escaped, e.g. a short figure with its tooltip) can come in opts
    function stat(label, value, cls = '', html = null) {
        return `<div class="stat ${cls}"><span class="cap">${esc(label)}</span><b class="num">${html ?? esc(value)}</b></div>`;
    }
    const bigLiters = (v) => PX.litersFig(v);
    const bigMoney = (v) => PX.moneyFig(v);

    function kpi(label, value, meta, opts = {}) {
        return `<section class="kpi ${opts.cls || ''}">
            <div class="kpi-top"><span class="cap">${esc(label)}${opts.hint ? ` ${hint(opts.hint)}` : ''}</span>${opts.tool || ''}</div>
            <b class="fig-l num ${opts.valueCls || ''}">${opts.html ? value : esc(value)}</b>
            <div class="kpi-meta">${meta}</div>
        </section>`;
    }

    // Overview: the process diagram is the heart, with the four numbers that matter above it
    function viewOverview() {
        const today = d.stats && d.stats.today;
        const cap = d.station.capacity || 1;
        const share = fillShare();
        const low = share < lowAt();
        const locked = `<span class="muted small">${esc(t('ui_tb_restricted'))}</span>`;

        const priceMeta = d.livePromo
            ? `<span class="tag warn">${esc(d.livePromo)}</span><s class="num muted">${esc(price(d.price))}</s>`
            : `<span>${esc(t('ui_tb_margin_l', { value: price(d.price - d.avgCost) }))}</span>`;
        const margin = today && today.revenue > 0 ? (today.profit / today.revenue) * 100 : 0;
        const kpis = [
            kpi(t('ui_tb_price_l'), price(d.livePrice), priceMeta, {
                valueCls: 'accent',
                tool: can('setPrice') ? `<button type="button" class="link" data-act="price-edit">${esc(t('ui_edit'))}</button>` : '',
            }),
            today ? kpi(t('ui_tb_sales_today'), bigMoney(today.revenue), `<span>${esc(t('ui_tb_fills_liters', { count: num(today.count), liters: PX.litersShort(today.liters) }))}</span>`, { html: true })
                : kpi(t('ui_tb_sales_today'), '—', locked),
            today ? kpi(t('ui_tb_profit_today'), bigMoney(today.profit), `<span>${esc(t('ui_tb_margin_n', { value: PX.pct(margin) }))}</span>`, { valueCls: today.profit < 0 ? 'neg' : 'pos', hint: t('ui_tb_profit_hint'), html: true })
                : kpi(t('ui_tb_profit_today'), '—', locked),
        ].join('');

        const tankread = `
            <div class="tankread">
                <div class="tr-label"><span class="cap">${esc(t('ui_tb_stock'))}</span></div>
                <b class="fig-l num ${low ? 'neg' : ''}">${bigLiters(d.stock)}</b>
                <span class="tr-sub">${n(`${Math.round(share * 100)}%`)} · ${esc(t('ui_tb_of_capacity', { capacity: PX.litersShort(cap) }))}</span>
                ${can('orderStock') ? `<button type="button" class="btn primary" data-act="go-order">${PX.ICONS.truck}${esc(t('ui_tb_order_fuel'))}</button>` : ''}
            </div>`;

        return `
            <div class="ov">
                <div class="kpis">${kpis}</div>
                <div class="ov-main">
                    <section class="panel mimic">
                        <header class="panel-head"><h3>${esc(t('ui_tb_process'))}</h3></header>
                        ${mimic()}
                        ${tankread}
                    </section>
                    <div class="ov-side">
                        ${card(t('ui_tb_last_7'), d.series ? chart() : PX.state('locked', t('ui_tb_restricted')), { cls: 'trend', tools: d.series && d.series.some((x) => x.revenue !== 0) ? legend() : '' })}
                        ${card(t('ui_tb_journal'), d.activity ? activityList(d.activity, 3) : PX.state('locked', t('ui_tb_restricted')),
                            { cls: 'feed', tools: d.activity && d.activity.length ? `<button type="button" class="link" data-act="go-ops">${esc(t('ui_tb_see_all'))}</button>` : '' })}
                    </div>
                </div>
            </div>`;
    }

    // the two ways to get fuel; whichever the server allows
    function supplyModes() {
        const out = [];
        if (d.supply.direct) out.push('direct');
        if (d.supply.tanker) out.push('tanker');
        return out;
    }

    function orderMode() {
        const modes = supplyModes();
        return modes.includes(ui.orderMode) ? ui.orderMode : modes[0];
    }

    function orderTotals() {
        const mode = orderMode();
        const litres = Math.floor(Number(ui.order) || 0);
        const m = 10 ** PX.cfg.decimals;
        const perLiter = mode ? d.supply[mode].perLiter : 0;
        const cost = Math.round(litres * perLiter * m) / m;
        const free = Math.max(0, Math.floor(d.station.capacity - d.stock - d.pending));
        let max = Math.min(d.supply.maxOrder, free);
        if (mode === 'tanker') max = Math.min(max, d.supply.tanker.maxLoad);
        return { mode, litres, cost, free, max };
    }

    function orderSummary() {
        const { litres, cost, max } = orderTotals();
        const balance = d.balance ?? null;
        const after = balance === null ? null : balance - cost;
        const valid = litres >= d.supply.minOrder && litres <= max && (after === null || after >= 0);
        let note = '';
        if (litres && litres < d.supply.minOrder) note = t('ui_tb_order_min', { min: liters(d.supply.minOrder) });
        else if (litres > max) note = t('ui_tb_order_max', { max: liters(max) });
        else if (after !== null && after < 0) note = t('ui_tb_order_short');
        return { valid, note, html: `
            <div class="kv"><span>${esc(t('ui_tb_total'))}</span><b class="num">${esc(money(cost))}</b></div>
            ${after !== null ? `<div class="kv"><span>${esc(t('ui_tb_account_after'))}</span><b class="num ${after < 0 ? 'neg' : ''}">${PX.moneyFig(after)}</b></div>` : ''}` };
    }

    function statusTag(o) {
        const left = o.dueAt && (o.status === 'pending' || o.status === 'in_transit')
            ? ` <span class="num" data-due="${o.dueAt}">${PX.countdown(o.dueAt - now())}</span>` : '';
        const cls = { pending: 'acc', awaiting: 'warn', in_transit: 'warn', delivered: 'good', failed: 'bad', cancelled: '' }[o.status] ?? '';
        return `<span class="tag ${cls}">${esc(t(`ui_tb_status_${o.status}`))}${left}</span>`;
    }

    // what happens next with an order, in plain words
    function nextStep(o) {
        const mine = o.driverId && o.driverId === d.me;
        if (o.status === 'pending') return t('ui_tb_next_direct');
        if (o.status === 'awaiting') {
            if (o.driverId && !mine && o.dueAt && o.dueAt > now()) return t('ui_tb_next_held', { driver: o.driver || '—' });
            return t('ui_tb_next_waiting');
        }
        if (o.status === 'in_transit') {
            const who = mine ? t('ui_tb_you_cap') : (o.driver || '—');
            return t(`ui_tb_next_run_${o.phase || 'depot'}`, { driver: who });
        }
        if (o.refunded > 0) return t('ui_tb_next_refunded', { amount: money(o.refunded) });
        return '';
    }

    function orderActions(o) {
        const open = ['pending', 'awaiting', 'in_transit'].includes(o.status);
        const mine = o.driverId && o.driverId === d.me;
        const heldByOther = o.status === 'awaiting' && o.driverId && !mine && o.dueAt && o.dueAt > now();
        let actions = '';
        if (o.status === 'awaiting' && can('deliver') && !d.supply.onMission && !heldByOther && d.supply.tanker) {
            actions += `<button type="button" class="btn primary sm" data-act="order-accept" data-id="${o.id}">${esc(t('ui_tb_take_run'))}</button>`;
        }
        if ((o.status === 'awaiting' || (o.status === 'in_transit' && mine)) && d.supply.tanker) {
            actions += `<button type="button" class="btn sm" data-act="gps" data-target="${o.status === 'in_transit' && o.phase && o.phase !== 'depot' && o.phase !== 'pickup' ? 'station' : 'depot'}">${esc(t('ui_tb_set_gps'))}</button>`;
        }
        if (o.status === 'awaiting' && d.supply.direct && can('orderStock')) {
            actions += `<button type="button" class="btn sm" data-act="order-direct" data-id="${o.id}" data-fee="${o.directFee || 0}">${esc(t('ui_tb_to_direct'))}</button>`;
        }
        if (d.supply.onMission === o.id) {
            actions += `<button type="button" class="btn danger sm" data-act="run-abort">${esc(t('ui_tb_abort_run'))}</button>`;
        }
        if (open && can('orderStock')) {
            actions += `<button type="button" class="btn ghost sm" data-act="order-cancel" data-id="${o.id}" data-status="${o.status}">${esc(t('ui_cancel'))}</button>`;
        }
        return actions;
    }

    function modeCard(mode, selected) {
        const s = d.supply[mode];
        const line = mode === 'direct'
            ? t('ui_tb_mode_direct_line', { minutes: s.minutes })
            : t('ui_tb_mode_tanker_line', { pay: money(s.driverPay) });
        return `<button type="button" class="mode-card ${selected ? 'on' : ''}" data-act="order-mode" data-mode="${mode}" aria-pressed="${selected}">
            <span class="mode-top"><b>${esc(t(`ui_tb_mode_${mode}`))}</b><span class="num">${esc(price(s.perLiter) + PX.perL())}</span></span>
            <small>${esc(line)}</small>
        </button>`;
    }

    function viewStock() {
        const { max, mode } = orderTotals();
        const summary = orderSummary();
        const modes = supplyModes();

        const tankBody = `
            <div class="tank">
                ${tankSvg()}
                <div class="stats">
                    ${stat(t('ui_tb_stock'), '', fillShare() < lowAt() ? 'neg' : '', bigLiters(d.stock))}
                    ${stat(t('ui_tb_capacity'), '', '', bigLiters(d.station.capacity))}
                    ${stat(t('ui_tb_on_order'), '', '', bigLiters(d.pending))}
                    ${stat(t('ui_tb_avg_cost'), `${price(d.avgCost)}${PX.perL()}`)}
                </div>
            </div>`;

        let orderBody;
        if (!can('orderStock')) orderBody = PX.state('locked', t('ui_tb_no_perm'));
        else if (!modes.length) orderBody = PX.state('locked', t('ui_tb_supply_off'));
        else {
            orderBody = `
            <div class="form">
                ${modes.length > 1 ? `<div class="mode-cards">${modes.map((m) => modeCard(m, m === mode)).join('')}</div>`
                    : `<p class="note">${esc(mode === 'direct' ? t('ui_tb_mode_direct_line', { minutes: d.supply.direct.minutes }) : t('ui_tb_mode_tanker_line', { pay: money(d.supply.tanker.driverPay) }))}</p>`}
                <label class="field"><span>${esc(t('ui_tb_liters'))} · ${n(`${price(d.supply[mode].perLiter)}${PX.perL()}`)}</span>
                    <input class="input num" type="number" min="${d.supply.minOrder}" max="${max}" step="100" value="${esc(ui.order)}" data-field="order" placeholder="${esc(t('ui_tb_min_n', { min: num(d.supply.minOrder) }))}"></label>
                <div class="chips">
                    ${[1000, 2500, 5000].filter((v) => v <= max).map((v) => `<button type="button" class="chip num ${Number(ui.order) === v ? 'on' : ''}" data-act="order-chip" data-liters="${v}">${num(v)} ${esc(PX.unitL())}</button>`).join('')}
                    ${max >= d.supply.minOrder ? `<button type="button" class="chip ${Number(ui.order) === max ? 'on' : ''}" data-act="order-chip" data-liters="${max}">${esc(t('ui_tb_fill_up'))}</button>` : ''}
                </div>
                <div class="kv-block" data-order-summary>${summary.html}</div>
                <p class="note ${summary.note ? 'neg' : ''}" data-order-note>${esc(summary.note)}</p>
                <button type="button" class="btn primary block" data-act="order" ${summary.valid ? '' : 'disabled'}>${PX.ICONS.truck}${esc(t('ui_tb_order_fuel'))}</button>
            </div>`;
        }

        const rows = (d.orders || []).map((o) => `<tr>
                <td class="muted">${n(`#${o.id}`)}</td>
                <td>${n(liters(o.liters))}<small class="sub-line">${esc(t(`ui_tb_mode_${o.mode === 'tanker' ? 'tanker' : 'direct'}`))}</small></td>
                <td>${n(money(o.total))}</td>
                <td>${statusTag(o)}<small class="sub-line" dir="auto">${esc(nextStep(o))}</small></td>
                <td class="end"><div class="row-actions">${orderActions(o)}</div></td>
            </tr>`).join('');

        const deliveries = rows ? `
            <table class="table orders">
                <thead><tr><th>#</th><th>${esc(t('ui_tb_liters'))}</th><th>${esc(t('ui_tb_cost'))}</th><th>${esc(t('ui_tb_status'))}</th><th></th></tr></thead>
                <tbody>${rows}</tbody>
            </table>` : PX.state('empty', t('ui_tb_no_orders'), can('orderStock') ? t('ui_tb_no_orders_sub') : '');

        return `
            <div class="fit-cols stock-cols">
                <div class="col">
                    ${card(t('ui_tb_tank'), tankBody, { cls: 'tank-card' })}
                    ${card(t('ui_tb_deliveries'), deliveries, { cls: 'grow' })}
                </div>
                <div class="col scroll-y">${card(t('ui_tb_order_fuel'), orderBody)}</div>
            </div>`;
    }

    function toLocalInput(unix) {
        const dt = new Date(unix * 1000);
        const pad = (v) => String(v).padStart(2, '0');
        return `${dt.getFullYear()}-${pad(dt.getMonth() + 1)}-${pad(dt.getDate())}T${pad(dt.getHours())}:${pad(dt.getMinutes())}`;
    }

    function promoPayload() {
        const p = ui.promo;
        const start = p.start === 'later' && p.startAt ? Math.floor(new Date(p.startAt).getTime() / 1000) : now();
        let end = start + Number(p.hours || 0) * 3600;
        if (p.hours === 'custom') end = p.endAt ? Math.floor(new Date(p.endAt).getTime() / 1000) : 0;
        return { name: p.name, kind: p.kind, value: Number(p.value), startsAt: start, endsAt: end, maxUses: p.maxUses ? Number(p.maxUses) : null };
    }

    let previewTimer = 0;
    function schedulePreview() {
        clearTimeout(previewTimer);
        ui.preview = null;
        renderPreview();
        if (!ui.promo.name || !ui.promo.value) return;
        ui.previewBusy = true;
        renderPreview();
        previewTimer = setTimeout(async () => {
            const result = await PX.post('tablet:action', { action: 'promo:preview', payload: { promo: promoPayload() } });
            ui.previewBusy = false;
            ui.preview = result;
            renderPreview();
        }, 350);
    }

    function previewHtml() {
        if (ui.previewBusy) return PX.state('loading');
        const p = ui.preview;
        if (!p) return PX.state('empty', t('ui_tb_preview_empty'));
        if (!p.ok) return PX.state('error', p.message || t('err_internal'));
        const v = p.preview;
        return `
            <div class="preview-price num"><s>${esc(price(v.base))}</s><b class="fig-xl accent">${esc(price(v.final))}</b><span class="unit">${esc(PX.perL())}</span></div>
            <div class="stats">
                ${stat(t('ui_tb_discount'), `−${price(v.discount)}`)}
                ${stat(t('ui_tb_promo_margin'), `${price(v.margin)} · ${PX.pct(v.marginPct)}`, v.margin < 0 ? 'neg' : 'pos')}
                ${stat(t('ui_tb_normal_margin'), `${price(v.baseMargin)} · ${PX.pct(v.baseMarginPct)}`)}
            </div>
            ${v.belowCost ? `<p class="note neg">${esc(t('ui_tb_below_cost'))}</p>` : ''}`;
    }

    function renderPreview() {
        const box = root.querySelector('[data-preview]');
        if (box) box.innerHTML = previewHtml();
        const publish = root.querySelector('[data-act="promo-publish"]');
        if (publish) publish.disabled = !ui.preview || !ui.preview.ok;
    }

    function promoForm() {
        const L = d.limits;
        const p = ui.promo;
        const durations = [1, 6, 24, 72, 168].filter((h) => h <= L.promoMaxHours);
        return `
            <div class="form">
                <label class="field"><span>${esc(t('ui_tb_promo_name'))}</span>
                    <input class="input" type="text" maxlength="${L.promoNameMax}" value="${esc(p.name)}" data-field="promo-name" placeholder="${esc(t('ui_tb_promo_name_ph'))}"></label>
                <div class="form-row">
                    <div class="field"><span>${esc(t('ui_tb_type'))}</span>
                        <div class="seg">
                            <button type="button" class="${p.kind === 'percent' ? 'on' : ''}" data-act="promo-kind" data-kind="percent">${esc(t('ui_tb_kind_percent'))}</button>
                            <button type="button" class="${p.kind === 'fixed' ? 'on' : ''}" data-act="promo-kind" data-kind="fixed">${esc(t('ui_tb_kind_fixed'))}</button>
                        </div>
                    </div>
                    <label class="field"><span>${esc(p.kind === 'percent' ? t('ui_tb_percent_off') : t('ui_tb_price_l'))}</span>
                        <input class="input num" type="number" step="${p.kind === 'percent' ? '1' : '0.01'}" min="0" value="${esc(p.value)}" data-field="promo-value"></label>
                </div>
                <div class="form-row">
                    <div class="field"><span>${esc(t('ui_tb_starts'))}</span>
                        <div class="seg">
                            <button type="button" class="${p.start === 'now' ? 'on' : ''}" data-act="promo-start" data-start="now">${esc(t('ui_tb_now'))}</button>
                            <button type="button" class="${p.start === 'later' ? 'on' : ''}" data-act="promo-start" data-start="later" ${L.scheduledPromos ? '' : `disabled title="${esc(t('ui_tb_unlock_schedule'))}"`}>${esc(t('ui_tb_later'))}</button>
                        </div>
                    </div>
                    <label class="field"><span>${esc(t('ui_tb_max_uses'))} ${hint(t('ui_tb_max_uses_hint'))}</span>
                        <input class="input num" type="number" min="0" step="1" value="${esc(p.maxUses)}" data-field="promo-uses" placeholder="∞"></label>
                </div>
                ${p.start === 'later' ? `<input class="input" type="datetime-local" value="${esc(p.startAt)}" data-field="promo-startat">` : ''}
                <div class="field"><span>${esc(t('ui_tb_duration'))}</span>
                    <div class="chips">
                        ${durations.map((h) => `<button type="button" class="chip num ${Number(p.hours) === h ? 'on' : ''}" data-act="promo-hours" data-hours="${h}">${h < 24 ? `${h}h` : `${h / 24}d`}</button>`).join('')}
                        <button type="button" class="chip ${p.hours === 'custom' ? 'on' : ''}" data-act="promo-hours" data-hours="custom">${esc(t('ui_tb_custom'))}</button>
                    </div>
                </div>
                ${p.hours === 'custom' ? `<input class="input" type="datetime-local" value="${esc(p.endAt)}" data-field="promo-endat">` : ''}
            </div>`;
    }

    function viewPromos() {
        const L = d.limits;
        const tools = can('managePromos') && !ui.creating
            ? `<button type="button" class="btn primary" data-act="promo-new">${PX.ICONS.plus}${esc(t('ui_tb_new_promo'))}</button>` : '';

        const editor = ui.creating ? `
            <div class="grid-2">
                ${card(t('ui_tb_new_promo'), promoForm(), { hint: t('ui_tb_promo_rules', { min: price(L.promoMinPrice), overlap: t(`ui_tb_overlap_${L.promoOverlap}`) }) })}
                ${card(t('ui_tb_preview'), `
                    <div class="preview" data-preview>${previewHtml()}</div>
                    <div class="row-actions end">
                        <button type="button" class="btn ghost" data-act="promo-cancel">${esc(t('ui_cancel'))}</button>
                        <button type="button" class="btn primary" data-act="promo-publish" ${ui.preview && ui.preview.ok ? '' : 'disabled'}>${esc(t('ui_tb_publish'))}</button>
                    </div>`, { cls: 'accent-top' })}
            </div>` : '';

        const tagClass = { live: 'good', scheduled: 'warn', stopped: 'bad' };
        const rows = (d.promos || []).map((p) => {
            const offer = p.kind === 'percent' ? `−${num(p.value, 0)}%` : price(p.value);
            const stoppable = (p.state === 'live' || p.state === 'scheduled') && can('managePromos');
            return `<tr>
                <td><b class="cell-strong">${esc(p.name)}</b></td>
                <td>${n(offer)}</td>
                <td>${n(p.price ? price(p.price) : '—')}</td>
                <td class="muted">${n(PX.dateTime(p.endsAt))}</td>
                <td>${n(`${num(p.uses)}${p.maxUses ? ` / ${num(p.maxUses)}` : ''}`)}</td>
                <td><span class="tag ${tagClass[p.state] || ''}">${esc(t(`ui_tb_promo_${p.state}`))}</span></td>
                <td class="end">${stoppable ? `<button type="button" class="btn danger sm" data-act="promo-stop" data-id="${p.id}">${esc(t('ui_tb_stop'))}</button>` : ''}</td>
            </tr>`;
        }).join('');

        const action = can('managePromos') && !ui.creating ? `<button type="button" class="btn sm" data-act="promo-new">${esc(t('ui_tb_new_promo'))}</button>` : '';
        const list = rows ? `
            <table class="table">
                <thead><tr><th>${esc(t('ui_tb_promo_name'))}</th><th>${esc(t('ui_tb_offer'))}</th><th>${esc(t('ui_tb_price_l'))}</th><th>${esc(t('ui_tb_ends'))}</th><th>${esc(t('ui_tb_uses'))}</th><th>${esc(t('ui_tb_status'))}</th><th></th></tr></thead>
                <tbody>${rows}</tbody>
            </table>` : PX.state('empty', t('ui_tb_no_promos'), can('managePromos') ? t('ui_tb_no_promos_sub') : '', rows ? '' : action);

        return `${pageTools('', tools)}${editor}${card(t('ui_tb_promotions'), list, { cls: 'grow' })}`;
    }

    // The station safe: the balance, and moving money between it and the player's own cash or bank.
    function safePanel(seeMoney) {
        const sf = d.safe;
        if (!seeMoney) return PX.state('locked', t('ui_tb_restricted'));
        const balance = `<b class="fig-l num pos">${bigMoney(d.balance)}</b>`;
        if (!sf || (!sf.canDeposit && !sf.canWithdraw)) return balance;
        if (sf.officeOnly && !sf.atOffice) return `${balance}<p class="note lock-note">${PX.ICONS.lock}<span>${esc(t('ui_tb_safe_office'))}</span></p>`;
        const acct = sf.accounts.includes(ui.safeAccount) ? ui.safeAccount : sf.accounts[0];
        return `${balance}
            <div class="seg">${sf.accounts.map((a) => `
                <button type="button" class="${a === acct ? 'on' : ''}" aria-pressed="${a === acct}" data-act="safe-account" data-account="${esc(a)}">
                    ${esc(t(`account_${a}`))} <span class="seg-sub">${PX.moneyFig(sf.wallet[a] ?? 0)}</span></button>`).join('')}</div>
            <input class="input num" type="number" min="1" step="1" max="${sf.max}" data-field="safe-amount" placeholder="${esc(t('ui_tb_amount'))}">
            <div class="row-actions">
                ${sf.canDeposit ? `<button type="button" class="btn" data-act="safe-deposit">${esc(t('ui_tb_deposit'))}</button>` : ''}
                ${sf.canWithdraw ? `<button type="button" class="btn primary" data-act="withdraw">${esc(t('ui_tb_withdraw'))}</button>` : ''}
            </div>
            <p class="note">${esc(t('ui_tb_safe_note', { max: money(sf.max) }))}</p>`;
    }

    function viewOperations() {
        const s = d.stats;
        const seeMoney = d.balance !== null && d.balance !== undefined;

        const account = safePanel(seeMoney);

        const cols = d.extendedReports ? ['today', 'week', 'month', 'all'] : ['today', 'week'];
        const report = s ? `
            <table class="table report">
                <thead><tr><th></th>${cols.map((c) => `<th class="end">${esc(t(`ui_tb_period_${c}`))}</th>`).join('')}</tr></thead>
                <tbody>
                    <tr><td>${esc(t('ui_tb_revenue'))}</td>${cols.map((c) => `<td class="end">${n(money(s[c].revenue))}</td>`).join('')}</tr>
                    <tr><td><span class="with-hint">${esc(t('ui_tb_cogs'))} ${hint(t('ui_tb_cogs_hint'))}</span></td>${cols.map((c) => `<td class="end muted">${n(money(s[c].cogs))}</td>`).join('')}</tr>
                    <tr class="strong"><td>${esc(t('ui_tb_profit'))}</td>${cols.map((c) => `<td class="end ${s[c].profit < 0 ? 'neg' : 'pos'}">${n(money(s[c].profit))}</td>`).join('')}</tr>
                    <tr><td>${esc(t('ui_tb_liters'))}</td>${cols.map((c) => `<td class="end">${n(liters(s[c].liters))}</td>`).join('')}</tr>
                </tbody>
            </table>
            ${d.extendedReports ? '' : `<p class="note lock-note">${PX.ICONS.lock}<span>${esc(t('ui_tb_unlock_analytics'))}</span></p>`}` : PX.state('locked', t('ui_tb_restricted'));

        const L = d.limits;
        let owner = '';
        if (can('sell') && L.allowListing) {
            owner += d.listing.forSale ? `
                <div class="own-row"><span>${esc(t('ui_tb_listed_for', { price: money(d.listing.price) }))}</span>
                    <button type="button" class="btn ghost" data-act="unlist">${esc(t('ui_tb_unlist'))}</button></div>` : `
                <div class="own-row"><span>${esc(t('ui_tb_list_station'))}</span>
                    <div class="inline"><input class="input num" type="number" min="${L.listingMin}" max="${L.listingMax}" step="1000" data-field="listing" placeholder="${esc(t('ui_tb_from_n', { min: money(L.listingMin) }))}">
                    <button type="button" class="btn ghost" data-act="list">${esc(t('ui_tb_list'))}</button></div></div>`;
        }
        if (can('transfer') && L.allowTransfer) {
            if (ui.nearby === undefined) { ui.nearby = null; setTimeout(loadNearby, 0); }
            owner += `
                <div class="own-row"><span>${esc(t('ui_tb_transfer'))}</span>
                    ${nearbyPicker('transfer', `<button type="button" class="btn ghost" data-act="transfer">${esc(t('ui_tb_transfer_btn'))}</button>`)}</div>`;
        }
        if (can('sell') && d.role === 'owner' && L.allowStateSale) {
            owner += `
                <div class="own-row"><span>${esc(t('ui_tb_sell_state', { amount: money(d.stateRefund) }))}</span>
                    <button type="button" class="btn danger" data-act="sell-state">${esc(t('ui_tb_sell'))}</button></div>`;
        }

        const activity = d.activity ? activityList(d.activity, ui.showAllActivity ? 40 : 8) : PX.state('locked', t('ui_tb_restricted'));
        const more = d.activity && d.activity.length > 8
            ? `<button type="button" class="link" data-act="activity-toggle">${esc(ui.showAllActivity ? t('ui_tb_show_less') : t('ui_tb_see_all'))}</button>` : '';

        return `
            <div class="fit-cols ops-cols">
                <div class="col scroll-y">
                    ${card(t('ui_tb_safe'), account, { cls: 'account' })}
                    ${owner ? `<details class="panel expander"><summary class="panel-head"><h3>${esc(t('ui_tb_ownership'))}</h3>${chev}</summary><div class="panel-body">${owner}</div></details>` : ''}
                </div>
                <div class="col">
                    ${card(t('ui_tb_reports'), report)}
                    ${card(t('ui_tb_activity'), activity, { tools: more, cls: 'grow' })}
                </div>
            </div>`;
    }

    // the players standing next to you, by name: who you can hire or hand the station to
    function nearbyPicker(field, action) {
        const list = ui.nearby || [];
        if (!list.length) {
            return `<div class="near-empty"><span class="note">${esc(ui.nearby ? t('ui_tb_nobody_near') : t('ui_working'))}</span>
                <button type="button" class="btn sm ghost" data-act="nearby-refresh">${esc(t('ui_tb_refresh'))}</button></div>`;
        }
        return `<div class="inline"><select class="input" data-field="${field}">${list.map((p) => `<option value="${p.id}">${esc(p.name)}</option>`).join('')}</select>${action}</div>`;
    }

    async function loadNearby() {
        const result = await PX.post('tablet:action', { action: 'players:nearby', payload: {} });
        ui.nearby = result.ok ? result.players || [] : [];
        renderMain();
    }

    function roleOptions(selected, maxRank) {
        return (d.roles || []).filter((r) => r !== 'owner')
            .map((r) => `<option value="${r}" ${r === selected ? 'selected' : ''} ${RANK[r] >= maxRank ? 'disabled' : ''}>${esc(t(`role_${r}`))}</option>`).join('');
    }

    function viewStaff() {
        const myRank = RANK[d.role] || 0;
        const tools = can('manageStaff') && !ui.hiring
            ? `<button type="button" class="btn primary sm" data-act="hire-open">${PX.ICONS.plus}${esc(t('ui_tb_hire'))}</button>` : '';

        const hireForm = ui.hiring ? card(t('ui_tb_hire'), `
            <div class="hire">
                <div class="field"><span>${esc(t('ui_tb_player_near'))}</span>${nearbyPicker('hire-id', '')}</div>
                <label class="field"><span>${esc(t('ui_tb_role'))}</span><select class="input" data-field="hire-role">${roleOptions('employee', myRank)}</select></label>
                <div class="row-actions end">
                    <button type="button" class="btn ghost" data-act="hire-cancel">${esc(t('ui_cancel'))}</button>
                    <button type="button" class="btn primary" data-act="staff-hire" ${ui.nearby && ui.nearby.length ? '' : 'disabled'}>${esc(t('ui_tb_hire'))}</button>
                </div>
            </div>`, { hint: t('ui_tb_hire_hint', { max: d.limits.maxStaff }) }) : '';

        const rows = (d.staff || []).map((m) => {
            const manageable = can('manageStaff') && (RANK[m.role] || 0) < myRank;
            const self = m.citizenid === d.me;
            const role = manageable
                ? `<select class="input sm" data-change="staff-role" data-cid="${esc(m.citizenid)}">${roleOptions(m.role, myRank)}</select>`
                : `<span class="tag plain">${esc(t(`role_${m.role}`))}</span>`;
            let action = '';
            if (manageable) action = `<button type="button" class="btn ghost sm" data-act="staff-fire" data-cid="${esc(m.citizenid)}" data-name="${esc(m.name)}">${esc(t('ui_tb_remove'))}</button>`;
            else if (self && m.role !== 'owner') action = `<button type="button" class="btn ghost sm" data-act="staff-leave" data-cid="${esc(m.citizenid)}">${esc(t('ui_tb_leave'))}</button>`;
            return `<tr>
                <td><span class="person">${PX.lamp(m.online ? 'ok' : '')}<bdi>${esc(m.name || m.citizenid)}</bdi>${self ? `<span class="muted">· ${esc(t('ui_tb_you'))}</span>` : ''}</span></td>
                <td class="role-cell">${role}</td>
                <td class="end">${action}</td>
            </tr>`;
        }).join('');

        const team = `
            <table class="table">
                <thead><tr><th>${esc(t('ui_tb_name'))}</th><th>${esc(t('ui_tb_role'))}</th><th></th></tr></thead>
                <tbody>${rows}</tbody>
            </table>
            ${(d.staff || []).length <= 1 ? PX.state('empty', t('ui_tb_no_staff'), can('manageStaff') ? t('ui_tb_no_staff_sub') : '') : ''}`;

        const dot = (yes) => (yes ? `<span class="yes">${PX.lamp('ok')}</span>` : '<span class="no">—</span>');
        const matrix = d.roleMatrix ? card(t('ui_tb_permissions'), `
                    <table class="table matrix">
                        <thead><tr><th></th><th>${esc(t('role_owner'))}</th><th>${esc(t('role_manager'))}</th><th>${esc(t('role_employee'))}</th></tr></thead>
                        <tbody>${PERMS.map((p) => `<tr><td>${esc(t(`perm_${p}`))}</td><td>${dot(true)}</td><td>${dot(d.roleMatrix.manager[p])}</td><td>${dot(d.roleMatrix.employee[p])}</td></tr>`).join('')}</tbody>
                    </table>`, { cls: 'grow' }) : '';

        return `${hireForm}
            <div class="fit-cols staff-cols">
                <div class="col">${card(t('ui_tb_team'), team, { tools, cls: 'grow' })}</div>
                ${matrix ? `<div class="col">${matrix}</div>` : ''}
            </div>`;
    }

    // Upgrades: one tile per track with the current effect, the next one and its price
    // the sign and unit travel with the number, so Arabic keeps "+25%" in one piece
    const FX_FORMAT = {
        tank: (v) => `+${v}%`, supplier: (v) => `−${v}%`, logistics: (v) => `${v}%`, pumps: (v) => `+${v}%`,
        marketing: (v) => `+${v}`, team: (v) => `+${v}`, loyalty: (v) => `${v}%`,
    };

    function upgradeEffect(track, value) {
        if (!value) return t('ui_up_none');
        const format = FX_FORMAT[track];
        return t(`ui_up_fx_${track}`, { value: format ? format(num(value, 0)) : num(value, 0) });
    }

    function viewUpgrades() {
        const items = (d.upgrades || []).map((u) => {
            const pips = Array.from({ length: u.max }, (_, i) => `<i class="${i < u.level ? 'on' : ''}"></i>`).join('');
            let action;
            if (u.blocked === 'upgrade_max') {
                action = `<span class="tag good">${esc(t('ui_up_max'))}</span>`;
            } else if (u.blocked === 'upgrade_requires') {
                action = `<span class="tag plain">${esc(t('ui_up_requires', { track: t(`ui_up_name_${u.requires.track}`), level: u.requires.level }))}</span>`;
            } else if (can('upgrade')) {
                const afford = d.balance === null || d.balance === undefined || d.balance >= u.cost;
                action = `<button type="button" class="btn sm" data-act="upgrade" data-track="${esc(u.track)}" data-from="${u.level}" ${afford ? '' : 'disabled'}>${esc(t('ui_up_buy'))} ${n(money(u.cost))}</button>`;
            } else {
                action = `<b class="fig-s num muted">${esc(money(u.cost))}</b>`;
            }
            const next = u.nextValue !== null && u.nextValue !== undefined
                ? `<span class="up-next">${chev}<span>${esc(upgradeEffect(u.track, u.nextValue))}</span></span>` : '';
            return `
                <div class="up-row ${u.level ? 'owned' : ''}">
                    <span class="up-icon">${PX.ICONS[u.icon] || PX.ICONS.overview}</span>
                    <div class="up-main">
                        <div class="up-title"><b>${esc(t(`ui_up_name_${u.track}`))}</b><span class="pips" aria-label="${u.level} / ${u.max}">${pips}</span></div>
                        <div class="up-fx"><span>${esc(upgradeEffect(u.track, u.value))}</span>${next}</div>
                    </div>
                    <div class="up-action">${action}</div>
                </div>`;
        }).join('');

        const balance = d.balance !== null && d.balance !== undefined
            ? `<div class="page-balance"><span class="cap">${esc(t('ui_tb_account'))}</span><b class="fig-m num">${bigMoney(d.balance)}</b></div>` : '';
        return `${pageTools(balance)}<section class="panel up-list grow">${items || PX.state('empty', t('ui_up_empty'))}</section>`;
    }

    function viewPicker() {
        const list = (d.picker || []).map((s) => {
            const b = PX.brand(s.brand);
            return `
                <button type="button" class="pick" data-pick="${esc(s.id)}" style="--accent:${b.accent};--accent-ink:${b.ink}">
                    ${PX.wordmark(s.brand)}
                    <span class="pick-main"><b dir="ltr">${esc(s.label)}</b><small>${esc(t(`role_${s.role}`))}</small></span>
                    ${chev}
                </button>`;
        }).join('');
        return `<div class="picker-wrap">${card(t('ui_tb_pick_title'), `<div class="picker">${list}</div>`)}</div>`;
    }

    const VIEWS = { overview: viewOverview, stock: viewStock, promos: viewPromos, upgrades: viewUpgrades, operations: viewOperations, staff: viewStaff };

    function renderMain() {
        const main = root.querySelector('[data-view]');
        if (!main) return;
        if (loading) {
            main.innerHTML = `<div class="kpis">${'<section class="kpi"><div class="skeleton w40"></div><div class="skeleton big w80"></div><div class="skeleton w60"></div></section>'.repeat(3)}</div>
                <div class="grid-2 loading-grid">${'<section class="panel"><div class="skeleton w40"></div><div class="skeleton big w80"></div><div class="skeleton w60"></div></section>'.repeat(2)}</div>`;
        } else if (loadError) {
            main.innerHTML = `<div class="picker-wrap"><section class="panel">${PX.state('error', loadError, '', `<button type="button" class="btn" data-act="retry">${esc(t('ui_retry'))}</button>`)}</section></div>`;
        } else if (d.picker) {
            main.innerHTML = viewPicker();
        } else {
            main.innerHTML = VIEWS[tab]();
        }
        main.scrollTop = 0;
        main.dataset.page = loading || loadError ? 'state' : d && d.picker ? 'picker' : tab;
        fitOverview();
        root.querySelectorAll('[data-tab]').forEach((b) => b.classList.toggle('on', b.dataset.tab === tab));
        renderAlarms();
    }

    // The Overview never scrolls: the journal shows as many rows as fit at this screen size, at least one.
    function fitOverview() {
        const body = root.querySelector('.main[data-page="overview"] .ov-side .feed .panel-body');
        if (!body) return;
        const rows = [...body.querySelectorAll('tr')];
        rows.forEach((row) => { row.hidden = false; });
        for (let i = rows.length - 1; i > 0 && body.scrollHeight > body.clientHeight + 1; i -= 1) rows[i].hidden = true;
    }
    window.addEventListener('resize', fitOverview);

    function renderAlarms() {
        const box = root.querySelector('[data-alarm]');
        if (!box || !d) return;
        const list = d.picker || loading || loadError ? [] : alarms();
        box.hidden = !list.length;
        if (!list.length) { box.innerHTML = ''; return; }
        const a = list[0];
        box.className = `alarmstrip ${a.level === 'warn' ? 'warn' : ''}`;
        box.innerHTML = `${PX.lamp(a.level)}<span class="msg"><b>${esc(a.title)}</b> · ${esc(a.msg)}</span>
            ${list.length > 1 ? `<span class="tag plain">${esc(t('ui_tb_more', { count: list.length - 1 }))}</span>` : ''}`;
    }

    function renderTop() {
        const top = root.querySelector('[data-top]');
        if (!top || !d) return;
        const brandName = d.picker ? 'FUEL' : d.station.brand;
        PX.applyBrand(root, brandName);
        if (d.picker) {
            top.innerHTML = `${PX.wordmark('FUEL')}<div class="station"><b>${esc(t('ui_tb_device'))}</b></div>
                <div class="end"><time class="clock num" data-clock></time>
                <button type="button" class="icon-btn" data-act="close" aria-label="${esc(t('ui_close'))}">${PX.ICONS.close}</button></div>`;
            return;
        }
        const switcher = (d.myStations || []).length > 1
            ? `<select class="input switch" data-change="switch" aria-label="${esc(t('ui_tb_station'))}">${d.myStations.map((s) => `<option value="${esc(s.id)}" ${s.id === d.station.id ? 'selected' : ''}>${esc(s.label)}</option>`).join('')}</select>`
            : `<b dir="ltr">${esc(d.station.label)}</b>`;
        top.innerHTML = `
            ${PX.wordmark(d.station.brand)}
            <div class="station">${switcher}<span class="role">${esc(t(`role_${d.role}`))}</span></div>
            <div class="end"><time class="clock num" data-clock></time>
            <button type="button" class="icon-btn" data-act="close" aria-label="${esc(t('ui_close'))}">${PX.ICONS.close}</button></div>`;
    }

    function renderAll() {
        root.innerHTML = `
            <div class="housing fieldunit">
                <span class="cam" aria-hidden="true"></span>
                ${PX.cfg.credit ? `<span class="plate side" aria-hidden="true">${esc(PX.cfg.credit)}</span>` : ''}
                <div class="glass tb-screen">
                    <header class="topbar" data-top></header>
                    <nav class="tabs" ${d.picker ? 'hidden' : ''}>
                        ${TABS.map((name) => `<button type="button" class="tab" data-tab="${name}">${PX.ICONS[name]}<span>${esc(t(`ui_tab_${name}`))}</span></button>`).join('')}
                    </nav>
                    <div class="alarmstrip" data-alarm hidden></div>
                    <main class="main" data-view></main>
                </div>
            </div>`;
        renderTop();
        renderMain();
        tickClock();
    }

    function tickClock() {
        const el = root.querySelector('[data-clock]');
        if (el) el.textContent = new Date(now() * 1000).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' });
        root.querySelectorAll('[data-due]').forEach((node) => {
            node.textContent = PX.countdown(Number(node.dataset.due) - now());
        });
    }

    function refreshFrom(data) {
        d = data;
        loading = false;
        loadError = null;
        offset = (data.serverTime || 0) - Math.floor(Date.now() / 1000);
        renderTop();
        // don't pull an input out from under someone typing; redraw when they leave it
        const focused = document.activeElement;
        if (focused && root.contains(focused) && /INPUT|SELECT|TEXTAREA/.test(focused.tagName)) {
            pendingRender = true;
            return;
        }
        renderMain();
    }

    // the office keys open the tablet on the page that does the job
    function openPage(page) {
        if (page === 'price' && can('setPrice')) {
            editPrice();
        } else if (page === 'order') {
            tab = 'stock';
            renderMain();
            field('order')?.focus();
        } else if (page === 'ownership') {
            tab = 'operations';
            renderMain();
            const box = root.querySelector('details.expander');
            if (box) { box.open = true; box.scrollIntoView({ block: 'nearest' }); }
        }
    }

    // the price editor is a dialog, so the overview keeps its layout
    async function editPrice() {
        const L = d.limits;
        const body = `
            <div class="stepper">
                <button type="button" class="icon-btn lg" data-step="-0.05" aria-label="−0.05">−</button>
                <input class="input num big" type="number" step="0.01" min="${L.minPrice}" max="${L.maxPrice}" value="${Number(d.price).toFixed(2)}" data-dialog-price>
                <button type="button" class="icon-btn lg" data-step="0.05" aria-label="+0.05">+</button>
            </div>
            <p class="note">${esc(t('ui_tb_range', { min: price(L.minPrice), max: price(L.maxPrice) }))} · ${esc(t('ui_tb_avg_cost'))} ${n(`${price(d.avgCost)}${PX.perL()}`)}</p>`;
        const value = await PX.dialog({
            title: t('ui_tb_price_l'),
            body,
            html: true,
            confirmLabel: t('ui_save'),
            onOpen(modal) {
                const input = modal.querySelector('[data-dialog-price]');
                modal.querySelectorAll('[data-step]').forEach((b) => b.addEventListener('click', () => {
                    const next = Math.min(L.maxPrice, Math.max(L.minPrice, (Number(input.value) || d.price) + Number(b.dataset.step)));
                    input.value = next.toFixed(2);
                }));
                input.focus();
                input.select();
            },
            collect: (modal) => Number(modal.querySelector('[data-dialog-price]').value),
        });
        if (value === false || !(value > 0)) return;
        await act('price:set', { price: value }, t('ui_tb_price_saved', { price: price(value) }));
    }

    root.addEventListener('focusout', () => {
        if (!pendingRender) return;
        setTimeout(() => {
            const focused = document.activeElement;
            if (focused && root.contains(focused) && /INPUT|SELECT|TEXTAREA/.test(focused.tagName)) return;
            pendingRender = false;
            renderMain();
        }, 0);
    });

    const field = (name) => root.querySelector(`[data-field="${name}"]`);

    root.addEventListener('input', (event) => {
        const name = event.target.dataset.field;
        if (!name) return;
        const value = event.target.value;

        if (name === 'order') {
            ui.order = value;
            const summary = orderSummary();
            const box = root.querySelector('[data-order-summary]');
            if (box) box.innerHTML = summary.html;
            const note = root.querySelector('[data-order-note]');
            if (note) { note.textContent = summary.note; note.classList.toggle('neg', !!summary.note); }
            const btn = root.querySelector('[data-act="order"]');
            if (btn) btn.disabled = !summary.valid;
        } else if (name.startsWith('promo-')) {
            const key = { 'promo-name': 'name', 'promo-value': 'value', 'promo-uses': 'maxUses', 'promo-startat': 'startAt', 'promo-endat': 'endAt' }[name];
            if (key) ui.promo[key] = value;
            schedulePreview();
        }
    });

    async function switchStation(stationId) {
        loading = true;
        renderMain();
        const result = await PX.post('tablet:switch', { stationId });
        loading = false;
        if (result.ok) {
            tab = 'overview';
            ui = freshUi();
            refreshFrom(result.data);
            renderMain();
        } else {
            loadError = result.message || t('err_internal');
            renderMain();
        }
    }

    root.addEventListener('change', async (event) => {
        const el = event.target;
        if (el.dataset.change === 'switch') switchStation(el.value);
        else if (el.dataset.change === 'staff-role') await act('staff:role', { citizenid: el.dataset.cid, role: el.value }, t('ui_tb_saved'));
    });

    root.addEventListener('click', async (event) => {
        const pick = event.target.closest('[data-pick]');
        if (pick) {
            await switchStation(pick.dataset.pick);
            if (d && !d.picker) renderAll();
            return;
        }

        const tabBtn = event.target.closest('[data-tab]');
        if (tabBtn) {
            tab = tabBtn.dataset.tab;
            pendingRender = false;
            renderMain();
            return;
        }

        const btn = event.target.closest('[data-act]');
        if (!btn || btn.disabled || !d) return;
        const a = btn.dataset.act;
        const redraw = () => renderMain();

        switch (a) {
            case 'close': PX.post('close'); break;
            case 'retry': switchStation(d.station.id); break;
            case 'go-order': tab = 'stock'; redraw(); field('order')?.focus(); break;
            case 'go-ops': tab = 'operations'; redraw(); break;
            case 'go-promo': tab = 'promos'; redraw(); break;
            case 'activity-toggle': ui.showAllActivity = !ui.showAllActivity; redraw(); break;
            case 'price-edit': editPrice(); break;
            case 'order-chip': ui.order = String(Math.max(0, Number(btn.dataset.liters) || 0)); redraw(); break;
            case 'order': {
                const { litres, cost } = orderTotals();
                const ok = await PX.confirm({ title: t('ui_tb_order_fuel'), body: `${t('ui_tb_order_confirm', { liters: liters(litres), cost: money(cost) })} ${t(`ui_tb_mode_${orderMode()}`)}.`, confirmLabel: t('ui_tb_order_fuel') });
                if (ok) {
                    const result = await act('order:create', { liters: litres, mode: orderMode() }, t(orderMode() === 'tanker' ? 'ui_tb_order_placed_tanker' : 'ui_tb_order_placed'), btn);
                    if (result.ok) ui.order = '';
                }
                break;
            }
            case 'order-cancel': {
                const transit = btn.dataset.status === 'in_transit';
                const ok = await PX.confirm({
                    title: t('ui_tb_cancel_order'),
                    body: transit ? t('ui_tb_cancel_transit', { pct: PX.num(d.supply.refundOnCancel * 100, 0) }) : t('ui_tb_cancel_full'),
                    confirmLabel: t('ui_tb_cancel_order'), danger: true,
                });
                if (ok) await act('order:cancel', { orderId: Number(btn.dataset.id) }, t('ui_tb_order_cancelled'), btn);
                break;
            }
            case 'order-mode': ui.orderMode = btn.dataset.mode; redraw(); break;
            case 'gps': {
                const target = btn.dataset.target === 'station' && d.supply.unload
                    ? { target: 'station', x: d.supply.unload.x, y: d.supply.unload.y } : { target: 'depot' };
                const result = await PX.post('tablet:gps', target);
                PX.toast(result.ok ? t('ui_tb_gps_set') : t('err_internal'), result.ok ? 'ok' : 'error');
                break;
            }
            case 'order-direct': {
                const ok = await PX.confirm({ title: t('ui_tb_to_direct'), body: t('ui_tb_to_direct_body', { fee: money(Number(btn.dataset.fee) || 0), minutes: d.supply.direct ? d.supply.direct.minutes : 0 }), confirmLabel: t('ui_tb_to_direct') });
                if (ok) await act('order:direct', { orderId: Number(btn.dataset.id) }, t('ui_tb_to_direct_done'), btn);
                break;
            }
            case 'order-accept': {
                const result = await act('order:accept', { orderId: Number(btn.dataset.id) }, null, btn);
                if (result.ok) PX.post('close');
                break;
            }
            case 'run-abort': {
                const ok = await PX.confirm({ title: t('ui_tb_abort_run'), body: t('ui_tb_abort_body'), danger: true });
                if (ok) await act('tanker:abort', {}, null, btn);
                break;
            }
            case 'promo-new': ui.creating = true; ui.promo = freshPromo(); ui.preview = null; redraw(); field('promo-name')?.focus(); break;
            case 'promo-cancel': ui.creating = false; redraw(); break;
            case 'promo-kind': ui.promo.kind = btn.dataset.kind; redraw(); schedulePreview(); break;
            case 'promo-start':
                ui.promo.start = btn.dataset.start;
                if (ui.promo.start === 'later' && !ui.promo.startAt) ui.promo.startAt = toLocalInput(now() + 3600);
                redraw(); schedulePreview();
                break;
            case 'promo-hours':
                ui.promo.hours = btn.dataset.hours === 'custom' ? 'custom' : Number(btn.dataset.hours);
                if (ui.promo.hours === 'custom' && !ui.promo.endAt) ui.promo.endAt = toLocalInput(now() + 86400);
                redraw(); schedulePreview();
                break;
            case 'promo-publish': {
                if (!ui.preview || !ui.preview.ok) return;
                const result = await act('promo:create', { promo: promoPayload() }, t('ui_tb_promo_published'), btn);
                if (result.ok) { ui.creating = false; ui.promo = freshPromo(); ui.preview = null; redraw(); }
                break;
            }
            case 'promo-stop': {
                const ok = await PX.confirm({ title: t('ui_tb_stop_promo'), body: t('ui_tb_stop_promo_body'), danger: true });
                if (ok) await act('promo:stop', { promoId: Number(btn.dataset.id) }, t('ui_tb_promo_stopped_msg'), btn);
                break;
            }
            case 'safe-account': ui.safeAccount = btn.dataset.account; redraw(); break;
            case 'withdraw':
            case 'safe-deposit': {
                const amount = Number(field('safe-amount').value);
                const sf = d.safe || {};
                const account = (sf.accounts || []).includes(ui.safeAccount) ? ui.safeAccount : (sf.accounts || [])[0];
                if (!(amount > 0) || amount % 1 !== 0) { PX.toast(t('ui_tb_need_amount'), 'error'); field('safe-amount').focus(); break; }
                if (sf.max && amount > sf.max) { PX.toast(t('ui_tb_safe_note', { max: money(sf.max) }), 'error'); break; }
                const deposit = a === 'safe-deposit';
                const result = await act(deposit ? 'safe:deposit' : 'balance:withdraw', { amount, account },
                    t(deposit ? 'ui_tb_deposited' : 'ui_tb_withdrawn', { amount: money(amount), account: t(`account_${account}`) }), btn);
                if (result.ok && field('safe-amount')) field('safe-amount').value = '';
                break;
            }
            case 'list': {
                const value = Number(field('listing').value);
                if (!(value > 0)) { PX.toast(t('ui_tb_need_amount'), 'error'); field('listing').focus(); return; }
                const ok = await PX.confirm({ title: t('ui_tb_list'), body: t('ui_tb_list_confirm', { price: money(value) }) });
                if (ok) await act('owner:list', { price: value }, t('ui_tb_listed'), btn);
                break;
            }
            case 'unlist': await act('owner:unlist', {}, t('ui_tb_unlisted'), btn); break;
            case 'nearby-refresh': ui.nearby = null; redraw(); await loadNearby(); break;
            case 'transfer': {
                const sel = field('transfer');
                const id = Number(sel && sel.value);
                if (!(id > 0)) return;
                const name = sel.options[sel.selectedIndex].text;
                const ok = await PX.confirm({ title: t('ui_tb_transfer'), body: t('ui_tb_transfer_confirm', { name }), danger: true });
                if (ok) await act('owner:transfer', { targetId: id }, t('ui_tb_offer_sent', { name }), btn);
                break;
            }
            case 'sell-state': {
                const ok = await PX.confirm({
                    title: t('ui_tb_sell'), body: t('ui_tb_sell_state_confirm', { amount: money(d.stateRefund), balance: money(d.balance || 0) }),
                    confirmLabel: t('ui_tb_sell'), danger: true,
                });
                if (ok) await act('owner:sellState', {}, t('ui_tb_sold_state'), btn);
                break;
            }
            case 'upgrade': {
                const u = (d.upgrades || []).find((x) => x.track === btn.dataset.track);
                if (!u) return;
                const ok = await PX.confirm({
                    title: t('ui_up_confirm', { track: t(`ui_up_name_${u.track}`), level: u.level + 1 }),
                    // each part is isolated so Arabic keeps the order now, next, price
                    body: `<p class="note"><bdi>${esc(upgradeEffect(u.track, u.value))}</bdi> ${PX.cfg.rtl ? '←' : '→'} <bdi>${esc(upgradeEffect(u.track, u.nextValue))}</bdi> · ${n(money(u.cost))}</p>`,
                    html: true,
                    confirmLabel: t('ui_up_buy'),
                });
                if (ok) await act('upgrade:buy', { track: u.track, from: Number(btn.dataset.from) }, t('ui_up_done', { track: t(`ui_up_name_${u.track}`), level: u.level + 1 }), btn);
                break;
            }
            case 'hire-open': ui.hiring = true; ui.nearby = null; redraw(); await loadNearby(); break;
            case 'hire-cancel': ui.hiring = false; redraw(); break;
            case 'staff-hire': {
                const sel = field('hire-id');
                const id = Number(sel && sel.value);
                if (!(id > 0)) return;
                const name = sel.options[sel.selectedIndex].text;
                const result = await act('staff:hire', { targetId: id, role: field('hire-role').value }, t('ui_tb_offer_sent', { name }), btn);
                if (result.ok) { ui.hiring = false; redraw(); }
                break;
            }
            case 'staff-fire': {
                const ok = await PX.confirm({ title: t('ui_tb_remove'), body: t('ui_tb_remove_confirm', { name: btn.dataset.name }), danger: true });
                if (ok) await act('staff:fire', { citizenid: btn.dataset.cid }, t('ui_tb_removed'), btn);
                break;
            }
            case 'staff-leave': {
                const ok = await PX.confirm({ title: t('ui_tb_leave'), body: t('ui_tb_leave_confirm'), danger: true });
                if (ok) await act('staff:fire', { citizenid: btn.dataset.cid }, null, btn);
                break;
            }
            default: break;
        }
    });

    return {
        open(data) {
            tab = 'overview';
            ui = freshUi();
            loading = false;
            loadError = null;
            d = data;
            if (data.picker) d.serverTime = Math.floor(Date.now() / 1000);
            offset = (data.serverTime || 0) - Math.floor(Date.now() / 1000);
            renderAll();
            clearInterval(ticker);
            ticker = setInterval(tickClock, 1000);
            if (data.page && !data.picker) openPage(data.page);
        },
        message(action, data) {
            if (action === 'tablet:data' && data) refreshFrom(data);
        },
        close() {
            clearInterval(ticker);
            clearTimeout(previewTimer);
            d = null;
            root.innerHTML = '';
        },
    };
})();
