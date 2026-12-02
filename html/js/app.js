// pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
// Routes messages from Lua to the screen that is open.

(() => {
    const screens = { office: window.PxOffice, tablet: window.PxTablet, pump: window.PxPump, offer: window.PxOffer };
    const stage = document.getElementById('stage');
    let current = null;

    function show(name) {
        for (const key of Object.keys(screens)) {
            const el = document.getElementById(key);
            if (el) el.hidden = key !== name;
        }
        stage.hidden = !name;
        stage.dataset.screen = name || '';
    }

    function open(name, data) {
        if (!screens[name]) return;
        if (current && current !== name && screens[current].close) screens[current].close();
        current = name;
        show(name);
        screens[name].open(data || {});
    }

    function closeAll() {
        if (PX.modalClose) PX.modalClose();
        if (current && screens[current].close) screens[current].close();
        current = null;
        show(null);
    }

    window.addEventListener('message', (event) => {
        const msg = event.data;
        if (!msg || typeof msg.action !== 'string') return;

        if (msg.action === 'init') PX.applyInit(msg);
        else if (msg.action === 'open') open(msg.screen, msg.data);
        else if (msg.action === 'close') closeAll();
        else if (msg.action === 'hud') window.PxHud.set(msg.kind, msg.data);
        else if (current && screens[current].message) screens[current].message(msg.action, msg.data);
    });

    document.addEventListener('keydown', (event) => {
        // function keys belong to the screens (the office uses F1 to F6); the browser must not act on them
        if (current && /^F\d{1,2}$/.test(event.key)) event.preventDefault();
        if (event.key !== 'Escape' || !current) return;
        event.preventDefault();
        if (PX.modalClose) {
            PX.modalClose();
            return;
        }
        PX.post('close');
    });

    PX.post('ready');
})();
