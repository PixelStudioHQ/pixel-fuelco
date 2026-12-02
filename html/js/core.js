// pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
// Shared bits for the three screens: talking to Lua, text, number formats, dialogs, brands and the LCD digits.

const PX = (() => {
    const inGame = typeof GetParentResourceName === 'function';
    const resource = inGame ? GetParentResourceName() : 'pixel-fuelco';
    const cfg = { locale: {}, rtl: false, lang: 'en', currency: '$', decimals: 0, brands: {} };

    // In Arabic, a value like "20,000 L" dropped into a sentence gets reordered by the bidi rules.
    // Wrapping each value in first-strong isolate marks keeps it in one piece.
    function t(key, vars) {
        let text = cfg.locale[key] ?? key;
        if (vars) {
            text = text.replace(/\{(\w+)\}/g, (match, name) => {
                if (vars[name] === undefined || vars[name] === null) return match;
                return cfg.rtl ? `\u2068${vars[name]}\u2069` : String(vars[name]);
            });
        }
        return text;
    }

    function post(name, data = {}) {
        if (!inGame) return Promise.resolve(window.pxDev ? window.pxDev(name, data) : { ok: true });
        return fetch(`https://${resource}/${name}`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json; charset=UTF-8' },
            body: JSON.stringify(data),
        })
            .then((res) => res.json())
            .catch(() => ({ ok: false, err: 'timeout', message: t('err_timeout') }));
    }

    const escapes = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
    const esc = (value) => String(value ?? '').replace(/[&<>"']/g, (c) => escapes[c]);

    function num(value, decimals = 0) {
        return Number(value || 0).toLocaleString('en-US', { minimumFractionDigits: decimals, maximumFractionDigits: decimals });
    }

    // the minus goes before the currency sign: −$12, not $-12
    const sign = (value) => (Number(value) < 0 ? '−' : '');
    const money = (value) => sign(value) + cfg.currency + num(Math.abs(Number(value) || 0), cfg.decimals);
    const signedMoney = money;
    const price = (value) => sign(value) + cfg.currency + num(Math.abs(Number(value) || 0), 2);
    // whole numbers stay whole, anything with a fraction keeps the given decimals
    // the unit follows the language: 712 L, or 712 لتر
    const unitL = () => t('unit_l');
    const perL = () => t('unit_per_l');
    const liters = (value, decimals = 0) => `${num(value, Number(value) % 1 === 0 ? 0 : decimals)} ${unitL()}`;
    const pct = (value, decimals = 1) => `${num(value, decimals)}%`;

    // Big figures in a tile or on a key: $1.2M instead of $1,234,567, so a rich station never spills out.
    // fig() wraps it with the full value on hover.
    function short(value, unit = '') {
        const v = Math.abs(Number(value) || 0);
        // 999,999,999 reads $1.0B, not $1,000M
        const pick = v >= 999.95e6 ? [1e9, 'B'] : v >= 1e6 ? [1e6, 'M'] : null;
        if (!pick) return null;
        const scaled = v / pick[0];
        return `${num(scaled, scaled >= 100 ? 0 : 1)}${pick[1]}${unit}`;
    }
    const moneyShort = (value) => {
        const s = short(value);
        return s ? sign(value) + cfg.currency + s : money(value);
    };
    const litersShort = (value) => short(value, ` ${unitL()}`) || liters(value);
    // markup for a figure: the short form, the exact one in the tooltip
    const fig = (full, shown) => `<span class="num" ${shown !== full ? `title="${esc(full)}"` : ''}>${esc(shown)}</span>`;
    const moneyFig = (value) => fig(money(value), moneyShort(value));
    const litersFig = (value) => fig(liters(value), litersShort(value));

    function dateTime(unix) {
        if (!unix) return '—';
        const d = new Date(unix * 1000);
        return d.toLocaleString(cfg.lang === 'ar' ? 'ar-EG-u-nu-latn' : 'en-GB', {
            day: '2-digit', month: 'short', hour: '2-digit', minute: '2-digit',
        });
    }

    // today shows the time, older days the date; short enough for a list column
    function shortTime(unix) {
        if (!unix) return '—';
        const d = new Date(unix * 1000);
        const today = new Date();
        const pad = (v) => String(v).padStart(2, '0');
        if (d.toDateString() === today.toDateString()) return `${pad(d.getHours())}:${pad(d.getMinutes())}`;
        return `${pad(d.getDate())}/${pad(d.getMonth() + 1)}`;
    }

    function countdown(seconds) {
        seconds = Math.max(0, Math.floor(seconds));
        const h = Math.floor(seconds / 3600);
        const m = Math.floor((seconds % 3600) / 60);
        const s = seconds % 60;
        if (h > 0) return `${h}h ${String(m).padStart(2, '0')}m`;
        return `${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`;
    }

    function toast(message, kind = 'info') {
        if (!message) return;
        const box = document.getElementById('toasts');
        const el = document.createElement('div');
        el.className = `toast toast-${kind}`;
        el.dir = 'auto';
        el.textContent = message;
        box.appendChild(el);
        setTimeout(() => el.classList.add('out'), 3600);
        setTimeout(() => el.remove(), 4000);
    }

    // A dialog in the same carbon as the screens. body may be text or, with html: true, markup the caller escaped.
    // onOpen lets a caller wire its own fields; collect returns what the dialog resolves with on confirm.
    function dialog({ title, body, html = false, confirmLabel, danger = false, wide = false, onOpen, collect }) {
        const modal = document.getElementById('modal');
        modal.className = 'modal';
        modal.innerHTML = `
            <div class="modal-card ${wide ? 'wide' : ''} ${danger ? 'danger' : ''}" role="dialog" aria-modal="true">
                <h3>${esc(title)}</h3>
                ${body ? (html ? `<div class="modal-body">${body}</div>` : `<p>${esc(body)}</p>`) : ''}
                <div class="modal-actions">
                    <button type="button" class="btn ghost" data-answer="no">${esc(t('ui_cancel'))}</button>
                    <button type="button" class="btn ${danger ? 'danger' : 'primary'}" data-answer="yes">${esc(confirmLabel || t('ui_confirm'))}</button>
                </div>
            </div>`;
        modal.hidden = false;
        if (onOpen) onOpen(modal);
        else modal.querySelector('[data-answer="yes"]').focus();

        return new Promise((resolve) => {
            const done = (answer) => {
                const value = answer && collect ? collect(modal) : answer;
                modal.hidden = true;
                modal.innerHTML = '';
                PX.modalClose = null;
                resolve(value);
            };
            PX.modalClose = () => done(false);
            modal.querySelectorAll('[data-answer]').forEach((btn) => {
                btn.addEventListener('click', () => done(btn.dataset.answer === 'yes'));
            });
        });
    }

    const confirm = (opts) => dialog(opts);

    // seven segment digits drawn in SVG, with the unlit segments faintly visible like a real LCD
    const SEGMENTS = {
        a: '9,2 31,2 34,5 31,8 9,8 6,5',
        b: '35,6 38,9 38,31 35,34 32,31 32,9',
        c: '35,36 38,39 38,61 35,64 32,61 32,39',
        d: '9,62 31,62 34,65 31,68 9,68 6,65',
        e: '5,36 8,39 8,61 5,64 2,61 2,39',
        f: '5,6 8,9 8,31 5,34 2,31 2,9',
        g: '9,32 31,32 34,35 31,38 9,38 6,35',
    };
    const GLYPHS = {
        0: 'abcdef', 1: 'bc', 2: 'abged', 3: 'abgcd', 4: 'fgbc', 5: 'afgcd', 6: 'afgedc',
        7: 'abc', 8: 'abcdefg', 9: 'abcdfg', '-': 'g', ' ': '', E: 'adefg', r: 'eg', F: 'aefg', L: 'def', P: 'abefg',
    };

    function segBuild(el, slots) {
        el.innerHTML = '';
        el.dataset.slots = slots;
        el.setAttribute('dir', 'ltr');
        el.classList.add('seg7');
        for (let i = 0; i < slots; i += 1) {
            const cell = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
            cell.setAttribute('viewBox', '0 0 46 70');
            cell.setAttribute('class', 'seg-cell');
            let inner = '<g transform="skewX(-6) translate(4 0)">';
            for (const [name, points] of Object.entries(SEGMENTS)) {
                inner += `<polygon class="seg" data-s="${name}" points="${points}"/>`;
            }
            inner += '</g><circle class="seg dp" cx="42" cy="66" r="2.8"/>';
            cell.innerHTML = inner;
            el.appendChild(cell);
        }
    }

    function segSet(el, text) {
        const slots = Number(el.dataset.slots || 0);
        if (!slots) return;

        const cells = [];
        for (const ch of String(text)) {
            if (ch === '.' && cells.length) cells[cells.length - 1].dp = true;
            else cells.push({ ch, dp: false });
        }
        while (cells.length < slots) cells.unshift({ ch: ' ', dp: false });
        const visible = cells.slice(cells.length - slots);

        const svgs = el.children;
        visible.forEach((cell, i) => {
            const lit = GLYPHS[cell.ch] ?? '';
            for (const seg of svgs[i].querySelectorAll('polygon')) {
                seg.classList.toggle('on', lit.includes(seg.dataset.s));
            }
            svgs[i].querySelector('.dp').classList.toggle('on', cell.dp);
        });
    }

    const ICONS = {
        overview: '<svg viewBox="0 0 24 24"><path d="M3 13h8V3H3zm10 8h8V11h-8zM3 21h8v-6H3zm10-18v6h8V3z"/></svg>',
        stock: '<svg viewBox="0 0 24 24"><path d="M7 2h10l1 3v15a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2V5zm1 6v12h8V8zm1 7h6v4H9z"/></svg>',
        promos: '<svg viewBox="0 0 24 24"><path d="M21.4 11.6l-9-9A2 2 0 0 0 11 2H4a2 2 0 0 0-2 2v7c0 .6.2 1.1.6 1.4l9 9a2 2 0 0 0 2.8 0l7-7a2 2 0 0 0 0-2.8zM6.5 8a1.5 1.5 0 1 1 0-3 1.5 1.5 0 0 1 0 3z"/></svg>',
        operations: '<svg viewBox="0 0 24 24"><path d="M19.4 13a7.5 7.5 0 0 0 0-2l2.1-1.6-2-3.5-2.5 1a7.7 7.7 0 0 0-1.7-1L15 3.3h-4l-.4 2.6a7.7 7.7 0 0 0-1.7 1l-2.5-1-2 3.5L6.6 11a7.5 7.5 0 0 0 0 2l-2.1 1.6 2 3.5 2.5-1c.5.4 1.1.8 1.7 1l.4 2.6h4l.4-2.6c.6-.2 1.2-.6 1.7-1l2.5 1 2-3.5zM13 15.5a3.5 3.5 0 1 1 0-7 3.5 3.5 0 0 1 0 7z" transform="translate(-1 0)"/></svg>',
        staff: '<svg viewBox="0 0 24 24"><path d="M16 11a3 3 0 1 0 0-6 3 3 0 0 0 0 6zm-8 0a3 3 0 1 0 0-6 3 3 0 0 0 0 6zm0 2c-2.7 0-8 1.3-8 4v3h16v-3c0-2.7-5.3-4-8-4zm8 0c-.3 0-.7 0-1.1.1 1.3.9 2.1 2.2 2.1 3.9v3h7v-3c0-2.7-5.3-4-8-4z"/></svg>',
        close: '<svg viewBox="0 0 24 24"><path d="M18.3 5.7L12 12l6.3 6.3-1.4 1.4L10.6 13.4 4.3 19.7 2.9 18.3 9.2 12 2.9 5.7 4.3 4.3l6.3 6.3 6.3-6.3z" transform="translate(1.4 0)"/></svg>',
        pump: '<svg viewBox="0 0 24 24"><path d="M19.8 7.2l-3.5-3.5-1.1 1.1 2 2c-.9.4-1.5 1.2-1.5 2.2a2.5 2.5 0 0 0 2.5 2.5c.4 0 .7-.1 1-.2v7.2a1 1 0 0 1-2 0V14a2 2 0 0 0-2-2h-1V5a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v16h10v-7.5h1.5v5a2.5 2.5 0 0 0 5 0V9a2.5 2.5 0 0 0-.7-1.8zM12 10H6V5h6z"/></svg>',
        upgrades: '<svg viewBox="0 0 24 24"><path d="M12 3 4 11h5v4h6v-4h5zM5 17h14v2H5zm0 3h14v1H5z"/></svg>',
        plus: '<svg viewBox="0 0 24 24"><path d="M11 5h2v6h6v2h-6v6h-2v-6H5v-2h6z"/></svg>',
        edit: '<svg viewBox="0 0 24 24"><path d="M4 17.2V20h2.8l8.3-8.3-2.8-2.8zm15.7-9.5a1 1 0 0 0 0-1.4l-2-2a1 1 0 0 0-1.4 0l-1.6 1.6 2.8 2.8z"/></svg>',
        inbox: '<svg viewBox="0 0 24 24"><path d="M19 3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V5a2 2 0 0 0-2-2zm0 12h-4a3 3 0 0 1-6 0H5V5h14z"/></svg>',
        alert: '<svg viewBox="0 0 24 24"><path d="M12 2 1 21h22zm1 15h-2v-2h2zm0-4h-2V9h2z"/></svg>',
        lock: '<svg viewBox="0 0 24 24"><path d="M17 9h-1V7a4 4 0 0 0-8 0v2H7a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-9a2 2 0 0 0-2-2zm-7-2a2 2 0 0 1 4 0v2h-4z"/></svg>',
        chevron: '<svg viewBox="0 0 24 24"><path d="M8.6 16.6 13.2 12 8.6 7.4 10 6l6 6-6 6z"/></svg>',
        can: '<svg viewBox="0 0 24 24"><path d="M9 2h6v2h2.5L20 6.5V20a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V8l4-4h1zm-1 7v2h8V9z"/></svg>',
        backspace: '<svg viewBox="0 0 24 24"><path d="M22 5H8.4L2 12l6.4 7H22zm-4.3 9.9-1.4 1.4-2.8-2.9-2.8 2.9-1.4-1.4 2.8-2.9-2.8-2.8 1.4-1.4 2.8 2.8 2.8-2.8 1.4 1.4-2.8 2.8z"/></svg>',
        truck: '<svg viewBox="0 0 24 24"><path d="M20 8h-3V4H3a2 2 0 0 0-2 2v11h2a3 3 0 0 0 6 0h6a3 3 0 0 0 6 0h2v-5zM6 18.5a1.5 1.5 0 1 1 0-3 1.5 1.5 0 0 1 0 3zm13.5-9 2 2.5H17V9.5zM18 18.5a1.5 1.5 0 1 1 0-3 1.5 1.5 0 0 1 0 3z"/></svg>',
    };

    // the loading, empty and error blocks every list uses; action is optional markup for one button
    function state(kind, title, sub = '', action = '') {
        if (kind === 'loading') {
            return '<div class="state loading" aria-busy="true"><div class="skeleton w60"></div><div class="skeleton w40"></div></div>';
        }
        const icon = kind === 'error' ? ICONS.alert : kind === 'locked' ? ICONS.lock : ICONS.inbox;
        return `<div class="state ${kind}"><span class="state-icon">${icon}</span><b dir="auto">${esc(title)}</b>${sub ? `<span dir="auto">${esc(sub)}</span>` : ''}${action}</div>`;
    }

    // Each station wears its lore brand. Config.Brands sets the colours; the wordmarks are drawn here in the
    // figure face so they stay in the type system. An unknown brand gets its name set as a plain wordmark.
    const BRAND_DEFAULTS = {
        RON: { accent: '#ff6a14', deep: '#c94a05', ink: '#140a04' },
        LTD: { accent: '#35c25a', deep: '#1f8a3a', ink: '#06140a' },
        XERO: { accent: '#2f8cff', deep: '#175fc0', ink: '#050d1a' },
        'GLOBE OIL': { accent: '#ffc21a', deep: '#c48f00', ink: '#121212' },
        FUEL: { accent: '#f5a524', deep: '#b8740a', ink: '#121212' },
    };
    const HEX = /^#[0-9a-fA-F]{6}$/;

    function brand(name) {
        const key = String(name || 'FUEL').toUpperCase();
        const conf = (cfg.brands && cfg.brands[key]) || BRAND_DEFAULTS[key] || BRAND_DEFAULTS.FUEL;
        const pick = (field) => (HEX.test(conf[field] || '') ? conf[field] : BRAND_DEFAULTS.FUEL[field]);
        return { key, name: key, accent: pick('accent'), deep: pick('deep'), ink: pick('ink') };
    }

    function wordmark(name, cls = '') {
        const key = String(name || 'FUEL').toUpperCase();
        if (key === 'RON') return `<span class="wm wm-ron ${cls}" dir="ltr"><span class="speed"><i></i><i></i><i></i></span><b>RON</b></span>`;
        if (key === 'LTD') return `<span class="wm wm-ltd ${cls}" dir="ltr"><b>LTD</b><small>GASOLINE</small></span>`;
        if (key === 'XERO') return `<span class="wm wm-xero ${cls}" dir="ltr"><b><em>X</em>ERO</b></span>`;
        if (key === 'GLOBE OIL') {
            return `<span class="wm wm-globe ${cls}" dir="ltr"><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="10"/><ellipse cx="12" cy="12" rx="4.5" ry="10"/><path d="M2 12h20M4 7h16M4 17h16"/></svg><b>GLOBE</b><small>OIL</small></span>`;
        }
        return `<span class="wm wm-plain ${cls}" dir="ltr"><b>${esc(key)}</b></span>`;
    }

    // the brand colours go on the element that holds the screen, so two screens never share a colour by accident
    function applyBrand(el, name) {
        const b = brand(name);
        // the screen and the page both carry it, so dialogs and toasts above the screen match it too
        for (const node of [el, document.documentElement]) {
            node.style.setProperty('--accent', b.accent);
            node.style.setProperty('--accent-deep', b.deep);
            node.style.setProperty('--accent-ink', b.ink);
        }
        el.dataset.brand = b.key;
        return b;
    }

    const lamp = (kind) => `<i class="lamp ${kind || ''}"></i>`;
    const screws = '<span class="screw tl"></span><span class="screw tr"></span><span class="screw bl"></span><span class="screw br"></span>';

    function applyInit(data) {
        cfg.locale = data.locale || {};
        cfg.rtl = !!data.rtl;
        cfg.lang = data.lang || 'en';
        cfg.currency = data.currency || '$';
        cfg.decimals = Number(data.decimals || 0);
        cfg.brands = data.brands || {};
        cfg.credit = data.credit || '';
        document.documentElement.lang = cfg.lang;
        document.documentElement.dir = cfg.rtl ? 'rtl' : 'ltr';
    }

    return {
        inGame, cfg, t, post, esc, num, money, signedMoney, price, liters, pct, dateTime, shortTime, countdown,
        moneyShort, litersShort, moneyFig, litersFig, fig, unitL, perL,
        toast, confirm, dialog, segBuild, segSet, ICONS, brand, wordmark, applyBrand, lamp, screws, applyInit, state, modalClose: null,
    };
})();
