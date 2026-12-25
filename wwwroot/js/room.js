/* Phòng chọn quán cho cả nhóm (Controllers/RoomController.cs). Máy chủ giữ toàn bộ trạng thái; hub chỉ báo "phòng vừa đổi",
 * trang tải lại rồi vẽ lại. Mã riêng của người dùng nằm trong localStorage của trình duyệt này. */
(function () {
    'use strict';
    var $ = function (id) { return document.getElementById(id); };
    var TRANSPORT = { walk: 'đi bộ', bike: 'xe đạp', motorbike: 'xe máy', car: 'ô tô' };
    // Tâm gần đúng của khu vực, cho người không bật định vị (trình duyệt chỉ cho định vị trên https / localhost)
    var AREAS = [['Quận 1', 10.7757, 106.7004], ['Quận 3', 10.7836, 106.6870], ['Quận 4', 10.7592, 106.7049], ['Quận 5', 10.7540, 106.6634],
        ['Quận 7', 10.7340, 106.7218], ['Quận 10', 10.7746, 106.6679], ['Bình Thạnh', 10.8106, 106.7091], ['Phú Nhuận', 10.7992, 106.6803],
        ['Tân Bình', 10.8015, 106.6526], ['Tân Phú', 10.7901, 106.6282], ['Gò Vấp', 10.8387, 106.6653], ['Bình Tân', 10.7654, 106.6038],
        ['Thủ Đức', 10.8494, 106.7537]];

    var code = $('room').dataset.code, state = null, busy = false, live = false, latest = 0;
    var token = code ? localStorage.getItem('room:' + code) : null;

    function esc(v) {
        return String(v == null ? '' : v).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
    }
    function km(v) { return v < 1 ? Math.round(v * 1000) + ' m' : String(v).replace('.', ',') + ' km'; }
    function say(text, error) {
        $('room-status').textContent = text || '';
        $('room-status').classList.toggle('is-error', !!error);
    }
    function show(id) { ['room-start', 'room-join', 'room-main'].forEach(function (x) { $(x).hidden = x !== id; }); }

    async function api(method, path, body) {
        var headers = { 'Accept': 'application/json' };
        if (body) headers['Content-Type'] = 'application/json';
        if (token) headers['X-Room-Token'] = token;
        var res;
        try { res = await fetch('/api/rooms' + path, { method: method, headers: headers, body: body && JSON.stringify(body) }); }
        catch (e) { throw new Error('Không kết nối được máy chủ. Bạn kiểm tra mạng rồi thử lại.'); }
        var data = await res.json().catch(function () { return {}; });
        if (!res.ok) {
            var err = new Error(res.status === 429 ? 'Bạn tạo phòng quá nhanh, chờ một phút rồi thử lại.' : data.message || 'Có lỗi xảy ra, bạn thử lại nhé.');
            err.status = res.status;
            throw err;
        }
        return data;
    }

    /** Chạy một thao tác: khoá nút, báo đang làm gì, báo lỗi. Xong thì load() chứ không vẽ kết quả trả về, vì nó có thể cũ hơn bản đang hiện. */
    async function act(doing, fn) {
        if (busy) return;
        busy = true;
        say(doing);
        if (state) drawActions();
        try { await fn(); say(''); }
        catch (e) {
            if (e.status === 409 || e.status === 401) await load();
            say(e.message, true);
        }
        busy = false;
        if (state) drawResult();
    }

    async function load() {
        var turn = ++latest;
        try {
            var s = await api('GET', '/' + code);
            if (turn === latest) draw(s);   // câu trả lời đến trễ không đè bản mới hơn
        } catch (e) {
            if (e.status === 404) { show('room-start'); say(e.message, true); } else say(e.message, true);
        }
    }

    function draw(s) {
        var first = !state || !state.me;
        state = s;
        document.title = s.title + ' - RestNDine';
        if (!s.me && s.status === 2) { show('room-start'); say('Nhóm “' + s.title + '” đã chốt quán nên phòng không nhận thêm người.', true); return; }
        if (!s.me) {
            $('j-title').textContent = s.title;
            $('j-who').textContent = 'Đang có trong phòng: ' + s.members.map(function (m) { return m.name; }).join(', ') + '.';
            show('room-join');
            return;
        }
        show('room-main');
        if (first) {
            $('r-title').textContent = s.title;
            $('r-code').textContent = s.code;
            $('n-text').value = s.me.need || '';
            var tr = document.querySelector('[name=n-tr][value="' + (s.me.transport || 'motorbike') + '"]');
            if (tr) tr.checked = true;
            fillFrom(s.me);
            connect();
        }
        $('n-save').textContent = s.me.need == null ? 'Gửi nhu cầu' : 'Cập nhật nhu cầu';
        $('form-need').hidden = s.status === 2;
        $('r-people').innerHTML = s.members.map(function (m) {
            var st = s.status === 1 && m.hasVoted ? 'Đã bỏ phiếu' : m.ready ? 'Đã sẵn sàng' : 'Đang nghĩ';
            return '<li><div><strong>' + esc(m.name) + '</strong>' + (m.isHost ? ' (tạo phòng)' : '') + (m.id === s.me.id ? ' (bạn)' : '') +
                (m.ready ? '<p>' + (m.need ? esc(m.need) : 'Ăn gì cũng được') + ', ' + TRANSPORT[m.transport] + '</p>' : '') +
                '</div><span class="state' + (m.ready ? ' done' : '') + '">' + st + '</span></li>';
        }).join('');
        drawResult();
    }

    function drawResult() {
        var s = state;
        if (!s || !s.me) return;
        var ready = s.members.filter(function (m) { return m.ready; }).length;
        $('r-message').textContent = s.status === 2 ? 'Nhóm đã chốt quán. Hẹn gặp mọi người ở đó!'
            : s.status === 1 ? (s.stale ? 'Có người vừa đổi nhu cầu nên gợi ý dưới đây đã cũ. ' : '') + s.message
            : ready < 2 ? 'Cần ít nhất 2 người gửi nhu cầu để tìm quán. Hiện có ' + ready + '.'
            : 'Đã có ' + ready + '/' + s.members.length + ' người gửi nhu cầu.' + (s.me.isHost ? '' : ' Chờ người tạo phòng bấm tìm quán.');
        $('r-notes').innerHTML = s.status === 1 ? s.notes.map(function (n) { return '<li>' + esc(n) + '</li>'; }).join('') : '';
        var picks = s.status === 2 ? s.picks.filter(function (p) { return p.place.placeId === s.chosenPlaceId; }) : s.picks;
        $('r-picks').innerHTML = picks.map(function (v) {
            var p = v.place, mine = s.me.votePlaceId === p.placeId, chosen = s.status === 2;
            return '<article class="room-pick' + (chosen ? ' is-chosen' : '') + '">' +
                '<img src="' + esc(p.image || p.fallbackImage) + '" data-fallback="' + esc(p.fallbackImage) + '" alt="" loading="lazy" />' +
                '<div><h3><a href="/?place=' + p.placeId + '" target="_blank" rel="noopener">' + esc(p.name) + '</a></h3>' +
                '<p class="meta">' + [p.rating ? String(p.rating.toFixed(1)).replace('.', ',') + ' sao (' + p.reviews.toLocaleString('vi-VN') + ' đánh giá)' : '',
                    p.price ? esc(p.price) : 'chưa rõ giá', esc(p.address)].filter(Boolean).join(' · ') + '</p>' +
                '<p>' + esc(p.why) + '</p>' +
                '<table><caption class="visually-hidden">Mức hợp của từng người với ' + esc(p.name) + '</caption>' +
                p.shares.map(function (m) {
                    return '<tr><th scope="row">' + esc(m.name) + '</th><td>' + km(m.km) + '</td><td' + (m.fits ? '>Đúng ý' : ' class="no">Nhường') +
                        (m.fits && m.reason ? ': ' + esc(m.reason) : '') + '</td></tr>';
                }).join('') + '</table>' +
                '<div class="room-vote">' + (chosen
                    ? '<a class="room-btn" href="https://www.google.com/maps/dir/?api=1&destination=' + p.lat + ',' + p.lng + '" target="_blank" rel="noopener">Chỉ đường</a>'
                    : '<button type="button" class="room-btn' + (mine ? '' : ' room-btn-ghost') + '" data-vote="' + p.placeId + '" aria-pressed="' + mine + '"' +
                      (busy ? ' disabled' : '') + '>' + (mine ? 'Bạn đã chọn quán này' : 'Chọn quán này') + '</button>') +
                '<span>' + v.votes + ' phiếu' + (v.voters.length ? ': ' + esc(v.voters.join(', ')) : '') + '</span></div></div></article>';
        }).join('');
        drawActions();
    }

    function drawActions() {
        var s = state, box = $('r-actions');
        if (!s.me || !s.me.isHost || s.status === 2) { box.innerHTML = ''; return; }
        var ready = s.members.filter(function (m) { return m.ready; }).length;
        var votes = s.picks.reduce(function (n, p) { return n + p.votes; }, 0);
        box.innerHTML = '<button type="button" class="room-btn' + (s.status === 1 && !s.stale ? ' room-btn-ghost' : '') + '" id="r-suggest"' +
            (busy || ready < 2 ? ' disabled' : '') + '>' + (s.status === 1 ? 'Tìm lại' : 'Tìm quán cho cả nhóm') + '</button> ' +
            (s.status === 1 && s.picks.length ? '<button type="button" class="room-btn" id="r-close"' + (busy || !votes ? ' disabled' : '') + '>Chốt quán nhiều phiếu nhất</button>' : '');
    }

    function fillFrom(me) {
        var html = '<option value="">Chọn nơi xuất phát</option>';
        if (me.lat != null) html += '<option value="' + me.lat + ',' + me.lng + '" selected>Nơi bạn đã chọn</option>';
        if (isSecureContext && navigator.geolocation) html += '<option value="gps">Vị trí hiện tại của tôi</option>';
        $('n-from').innerHTML = html + AREAS.map(function (a) { return '<option value="' + a[1] + ',' + a[2] + '">' + a[0] + '</option>'; }).join('');
    }

    function where() {
        var v = $('n-from').value;
        if (v !== 'gps') { var p = v.split(','); return Promise.resolve({ lat: +p[0], lng: +p[1] }); }
        return new Promise(function (ok, fail) {
            // Hộp xin quyền bị bỏ qua thì trình duyệt không báo gì (timeout bên dưới chỉ tính sau khi đã cho phép)
            setTimeout(function () { fail(new Error('Chưa lấy được vị trí. Bạn chọn khu vực trong danh sách nhé.')); }, 20000);
            navigator.geolocation.getCurrentPosition(function (p) { ok({ lat: p.coords.latitude, lng: p.coords.longitude }); },
                function () { fail(new Error('Không lấy được vị trí. Bạn chọn khu vực trong danh sách nhé.')); }, { timeout: 10000 });
        });
    }

    function connect() {
        var link = location.origin + '/nhom/' + code;
        try {
            var qr = qrcode(0, 'M');
            qr.addData(link);
            qr.make();
            $('r-qr').innerHTML = qr.createSvgTag({ cellSize: 6, margin: 12, scalable: true, title: 'Mã QR vào phòng ' + code });
        } catch (e) { $('r-qr-box').hidden = true; }
        // Hub không nối được (mạng chặn, chưa tải được thư viện) thì vẫn cập nhật bằng cách hỏi lại đều đặn
        setInterval(function () { if (!live && !document.hidden) load(); }, 5000);
        if (!window.signalR) return;
        var hub = new signalR.HubConnectionBuilder().withUrl('/roomHub').withAutomaticReconnect().configureLogging(signalR.LogLevel.Error).build();
        async function join() { live = await hub.invoke('Join', code, token); if (live) load(); }
        hub.on('changed', load);
        hub.onreconnecting(function () { live = false; });
        hub.onreconnected(join);
        async function start() {
            try { await hub.start(); await join(); } catch (e) { live = false; setTimeout(start, 10000); }
        }
        hub.onclose(function () { live = false; setTimeout(start, 10000); });
        start();
    }

    function enter(r) {
        localStorage.setItem('room:' + r.code, r.token);
        localStorage.setItem('room-name', r.name);
        if (r.code === code) { token = r.token; return load(); }
        location.href = '/nhom/' + r.code;
    }

    $('form-create').onsubmit = function (e) {
        e.preventDefault();
        var name = $('c-name').value;
        act('Đang tạo phòng…', async function () {
            var r = await api('POST', '', { title: $('c-title').value, name: name });
            enter({ code: r.code, token: r.token, name: name });
        });
    };
    $('form-code').onsubmit = function (e) { e.preventDefault(); location.href = '/nhom/' + encodeURIComponent($('g-code').value.trim().toUpperCase()); };
    $('form-join').onsubmit = function (e) {
        e.preventDefault();
        var name = $('j-name').value;
        act('Đang vào phòng…', async function () {
            var r = await api('POST', '/' + code + '/join', { name: name });
            await enter({ code: code, token: r.token, name: name });
        });
    };
    $('form-need').onsubmit = function (e) {
        e.preventDefault();
        $('n-save').disabled = true;
        act('Trợ lý đang đọc nhu cầu của bạn…', async function () {
            var p = await where();
            await api('PUT', '/' + code + '/need', { text: $('n-text').value, transport: document.querySelector('[name=n-tr]:checked').value, lat: p.lat, lng: p.lng }); await load();
        }).then(function () { $('n-save').disabled = false; });
    };
    $('r-picks').onclick = function (e) {
        var b = e.target.closest('[data-vote]');
        if (b) act('Đang ghi phiếu…', async function () {
            await api('POST', '/' + code + '/vote', { placeId: +b.dataset.vote, round: state.round }); await load();
        });
    };
    $('r-actions').onclick = function (e) {
        if (e.target.id === 'r-suggest') act('Đang tìm quán hợp với cả nhóm…', async function () { await api('POST', '/' + code + '/suggest'); await load(); });
        if (e.target.id === 'r-close') act('Đang chốt quán…', async function () { await api('POST', '/' + code + '/close', { round: state.round }); await load(); });
    };
    $('r-copy').onclick = async function () {
        var link = location.origin + '/nhom/' + code;
        try { await navigator.clipboard.writeText(link); say('Đã sao chép link mời.'); }
        catch (e) { window.prompt('Sao chép link này:', link); }   // trang http không được dùng clipboard
    };

    var known = localStorage.getItem('room-name') || '';
    $('c-name').value = known;
    $('j-name').value = known;
    if (code) load(); else show('room-start');
})();
