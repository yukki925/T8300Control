(function () {
  "use strict";
  const STATE_DIR = "/data/local/tmp/t8300_suite_ax";
  const DAEMON = STATE_DIR + "/daemon.sh";
  const D = "sh " + DAEMON;
  const PROFILE_NAME = { balanced: "Seimbang", performance: "Performa", extreme: "Maksimal", battery: "Hemat" };

  let BRIDGE = null;
  let daemonReady = false;
  let liveEnabled = true;
  let activeTab = "otomasi";
  let isActive = false;
  let polling = false;
  let inflight = 0;
  let lastEdit = 0;
  let queue = Promise.resolve();

  function $(id) { return document.getElementById(id); }
  function withBusy(btn, fn) {
    if (!btn || btn.disabled) return;
    btn.disabled = true;
    Promise.resolve().then(fn).finally(function () {
      setTimeout(function () { btn.disabled = false; }, 600);
    });
  }
  function esc(s) {
    return String(s).replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  }

  function showAlert(msg) {
    const el = $("bridgeAlert");
    el.textContent = msg || "";
    el.style.display = msg ? "block" : "none";
  }

  function toast(msg) {
    try {
      const b = findBridge();
      if (b && typeof b.obj.toast === "function") b.obj.toast(String(msg));
    } catch (e) {}
    const t = $("toast");
    t.textContent = msg;
    t.style.display = "block";
    clearTimeout(window._ctlToast);
    window._ctlToast = setTimeout(function () { t.style.display = "none"; }, 2400);
  }

  function askConfirm(text) {
    return new Promise(function (resolve) {
      $("confirmText").textContent = text;
      $("confirmBox").style.display = "flex";
      const done = function (v) {
        $("confirmBox").style.display = "none";
        $("confirmYes").onclick = null;
        $("confirmNo").onclick = null;
        resolve(v);
      };
      $("confirmYes").onclick = function () { done(true); };
      $("confirmNo").onclick = function () { done(false); };
    });
  }

  function findBridge() {
    if (BRIDGE) return BRIDGE;
    const names = ["ksu", "Axeron", "Shizuku"];
    for (let i = 0; i < names.length; i++) {
      try {
        const o = window[names[i]];
        if (o && typeof o.exec === "function") {
          BRIDGE = { name: names[i], obj: o };
          return BRIDGE;
        }
      } catch (e) {}
    }
    return null;
  }

  function parseJson(raw) {
    if (typeof raw !== "string") return null;
    const t = raw.trim();
    if (t.charAt(0) !== "{") return null;
    try { return JSON.parse(t); } catch (e) { return null; }
  }

  function rawExec(cmd, timeoutMs) {
    const b = findBridge();
    if (!b) return Promise.resolve({ ok: false, out: "", noBridge: true });
    return new Promise(function (resolve) {
      let done = false;
      let tm = null;
      const fin = function (r) {
        if (done) return;
        done = true;
        clearTimeout(tm);
        resolve(r);
      };
      tm = setTimeout(function () { fin({ ok: false, out: "timeout", timeout: true }); }, timeoutMs);
      try {
        if (b.name === "ksu") {
          const cb = "cb_" + Date.now() + "_" + Math.floor(Math.random() * 1e6);
          window[cb] = function (code, stdout, stderr) {
            try { delete window[cb]; } catch (e) { window[cb] = undefined; }
            const so = String(stdout || "").trim();
            fin({ ok: Number(code) === 0, out: so || String(stderr || "").trim() });
          };
          b.obj.exec(cmd, "{}", cb);
        } else {
          const ret = b.obj.exec(cmd, "{}");
          Promise.resolve(ret).then(function (r) {
            const j = parseJson(r);
            if (j) {
              const so = String(j.stdout || "").trim();
              fin({ ok: Number(j.errno) === 0, out: so || String(j.stderr || "").trim() });
            } else {
              fin({ ok: true, out: String(r || "").trim() });
            }
          }, function (e) { fin({ ok: false, out: String(e) }); });
        }
      } catch (e) {
        fin({ ok: false, out: String(e) });
      }
    });
  }

  function sh(cmd, timeoutSec) {
    const p = queue.then(function () { return rawExec(cmd, (timeoutSec || 40) * 1000); });
    queue = p.then(function () {}, function () {});
    return p;
  }

  async function ensureDaemon() {
    if (daemonReady) return true;
    const ver = window.DAEMON_VER || 322;
    const chk = await sh("grep -q '^DAEMON_VER=" + ver + "$' " + DAEMON + " 2>/dev/null && echo OK || echo MISSING");
    if (chk.noBridge) return false;
    if (chk.out.indexOf("OK") !== -1) { daemonReady = true; return true; }
    if (!window.DAEMON_B64) return false;
    const b64 = window.DAEMON_B64;
    let r = await sh("mkdir -p " + STATE_DIR + " && : > " + DAEMON + ".b64");
    for (let i = 0; i < b64.length; i += 12000) {
      r = await sh("printf %s '" + b64.slice(i, i + 12000) + "' >> " + DAEMON + ".b64");
    }
    r = await sh("base64 -d " + DAEMON + ".b64 > " + DAEMON + ".new && chmod 755 " + DAEMON + ".new && mv -f " + DAEMON + ".new " + DAEMON +
                 " && rm -f " + DAEMON + ".b64 && sh " + DAEMON + " restart >/dev/null 2>&1; echo INSTALLED");
    if (r.out.indexOf("INSTALLED") !== -1) { daemonReady = true; return true; }
    return false;
  }

  function parseKV(txt) {
    const m = {};
    String(txt || "").split(/\r?\n/).forEach(function (line) {
      const idx = line.indexOf("=");
      if (idx > 0) m[line.slice(0, idx).trim()] = line.slice(idx + 1).trim();
    });
    return m;
  }

  function syncControls(d) {
    $("selProfile").value = d.PROFILE || "balanced";
    $("swCore").checked = (d.RAM_TWEAK === "1" || d.CPU_TWEAK === "1" || d.GPU_TWEAK === "1");
    $("swTherm").checked = d.THERMAL_GUARD === "1";
    $("swOverride").checked = d.THERMAL_OVERRIDE === "1";
    $("selSafeTemp").value = d.MAX_SAFE_TEMP || "45";
    $("swChargeAuto").checked = d.AUTO_ON_PLUG === "1";
    $("swGameAuto").checked = d.GAME_AUTO === "1";
    $("selGameScale").value = d.GAME_DOWNSCALE || "0.8";
    $("selGameFps").value = d.GAME_FPS || "90";
    $("swNet").checked = d.NET_AUTO === "1";
    $("selDns").value = d.NET_DNS || "keep";
    if (document.activeElement !== $("inpDnsHost")) $("inpDnsHost").value = d.NET_DNS_HOST || "";
    $("dnsCustomRow").style.display = $("selDns").value === "custom" ? "flex" : "none";
  }

  async function refreshTelemetry() {
    if (!(await ensureDaemon())) {
      showAlert("Daemon belum terpasang atau Shizuku terputus.");
      return;
    }
    showAlert("");
    const res = await sh(D + " telemetry");
    if (!res.out) return;
    const d = parseKV(res.out);
    if (!d.VER) return; // timeout / keluaran rusak: jangan timpa status AKTIF dengan nilai kosong

    isActive = d.ACTIVE === "1";
    const badge = $("statusBadge");
    badge.textContent = d.HOT === "1" ? "PANAS" : (isActive ? "AKTIF" : "STANDAR");
    badge.className = "badge " + (isActive && d.HOT !== "1" ? "on" : "off");

    const vn = Number(d.VER || 322);
    const vStr = Math.floor(vn / 100) + "." + Math.floor((vn % 100) / 10) + "." + (vn % 10);
    $("socLine").textContent = (d.SOC || "Unisoc T8300") + " · " + (d.MODEL || "Android") + " · v" + vStr;
    $("profileLabel").textContent = PROFILE_NAME[d.PROFILE] || "Seimbang";

    $("tCpu").textContent = (d.CPU_MHZ || "--") + " · " + (d.MEM_PCT || 0) + "% RAM";
    $("tRam").textContent = "Daemon: " + (d.DAEMON_UP === "1" ? "jalan" : "mati");
    $("tBatt").textContent = (d.BATT_LVL || "--") + " · " + (d.BATT_TEMP || "--");
    $("tPwr").textContent = (d.PWR_SRC || "--") + " · " + (d.CUR_MA || "--");
    $("tDisp").textContent = (d.CUR_SIZE || "--") + " · " + (d.CUR_DPI || "--") + " dpi";
    $("tHz").textContent = "Hz: " + (d.PEAK_HZ || "--") + " / maks " + (d.MAX_HZ || "--");
    $("tNet").textContent = "Trafik: " + (d.TOT_TRAFFIC || "0 MB");
    $("tGame").textContent = d.GAME_ACTIVE === "1" && d.ACTIVE_GAME_PKG ? ("Boost: " + d.ACTIVE_GAME_PKG) : ("Game: " + (d.GAMES_CNT || 0) + " terdaftar");
    $("dnsNow").textContent = d.DNS_NOW || "--";

    if (inflight === 0 && Date.now() - lastEdit > 4000) syncControls(d);
  }

  async function refreshAudit() {
    if (!(await ensureDaemon())) return;
    const res = await sh(D + " audit", 40);
    const rows = String(res.out || "").split(/\r?\n/).filter(function (l) { return l.indexOf("AUD|") === 0; });
    $("auditList").innerHTML = rows.map(function (ln) {
      const p = ln.split("|");
      const st = (p[4] || "INFO").toLowerCase();
      const act = p[3] || "-";
      const extra = st === "beda" ? " (harus " + p[2] + ")" : "";
      return '<div class="audit-row"><span class="lbl">' + esc(p[1]) + '</span><span class="audit-val ' + st + '">' + esc(act + extra) + '</span></div>';
    }).join("") || "Belum ada data.";
  }

  async function refreshLogs() {
    if (!(await ensureDaemon())) return;
    const res = await sh(D + " logs");
    $("logBox").textContent = res.out || "Belum ada log.";
  }

  async function setCfg(k, v) {
    if (!(await ensureDaemon())) return false;
    inflight++; lastEdit = Date.now();
    try {
      const r = await sh(D + " setcfg " + k + " " + v);
      const ok = r.out.indexOf("OK") === 0;
      if (!ok) toast(r.out || "Gagal menyimpan");
      return ok;
    } finally { inflight--; lastEdit = Date.now(); }
  }

  async function reapply() {
    if (isActive) await sh(D + " apply", 90);
  }

  async function applyDns() {
    toast("Menerapkan DNS...");
    const r = await sh(D + " dns", 60);
    const o = r.out || "";
    if (o.indexOf("DNS_OK") !== -1) toast("DNS aktif: " + o.split(" ")[1]);
    else if (o.indexOf("DNS_FAILED") !== -1) { toast("DNS gagal (DoT?), dikembalikan"); $("selDns").value = "keep"; }
    else if (o.indexOf("DNS_REVERTED") !== -1) toast("DNS dikembalikan ke asli");
    else if (o.indexOf("DNS_OFF") !== -1) toast("Private DNS dimatikan");
    else if (o.indexOf("DNS_INVALID") !== -1) toast("Host DNS tidak valid");
    else toast("DNS tidak berubah");
    refreshTelemetry();
  }

  function copyText(txt) {
    if (navigator.clipboard && navigator.clipboard.writeText) {
      return navigator.clipboard.writeText(txt);
    }
    return new Promise(function (resolve, reject) {
      const ta = document.createElement("textarea");
      ta.value = txt; ta.style.position = "fixed"; ta.style.opacity = "0";
      document.body.appendChild(ta); ta.select();
      try { document.execCommand("copy") ? resolve() : reject(); } catch (e) { reject(e); }
      document.body.removeChild(ta);
    });
  }

  function bindEvents() {
    document.querySelectorAll(".tab").forEach(function (btn) {
      btn.addEventListener("click", function () {
        document.querySelectorAll(".tab").forEach(function (b) { b.classList.remove("active"); });
        document.querySelectorAll(".tab-panel").forEach(function (p) { p.classList.remove("active"); });
        btn.classList.add("active");
        activeTab = btn.getAttribute("data-tab");
        $("tab-" + activeTab).classList.add("active");
        if (activeTab === "auditlog") { refreshAudit(); refreshLogs(); }
      });
    });

    $("btnLive").addEventListener("click", function () {
      liveEnabled = !liveEnabled;
      $("btnLive").classList.toggle("active", liveEnabled);
      $("btnLive").textContent = liveEnabled ? "Live" : "Jeda";
    });

    $("btnApply").addEventListener("click", function () {
      withBusy($("btnApply"), async function () {
        toast("Mengaktifkan...");
        await sh(D + " apply", 90);
        await sh(D + " start");
        toast("T8300 Control aktif");
        lastEdit = 0;
        refreshTelemetry();
      });
    });

    $("btnRestore").addEventListener("click", function () {
      withBusy($("btnRestore"), async function () {
        toast("Memulihkan setelan asli...");
        await sh(D + " restore", 60);
        toast("Dipulihkan");
        lastEdit = 0;
        refreshTelemetry();
      });
    });

    $("btnClean").addEventListener("click", function () {
      withBusy($("btnClean"), async function () {
        await sh(D + " clean");
        toast("Membersihkan RAM...");
      });
    });

    $("btnResetUi").addEventListener("click", function () {
      withBusy($("btnResetUi"), async function () {
        toast("Restart SystemUI...");
        await sh(D + " resetsysui");
      });
    });

    $("selProfile").addEventListener("change", async function () {
      const v = $("selProfile").value;
      await setCfg("PROFILE", v);
      await reapply();
      lastEdit = Date.now();
      toast("Profil " + (PROFILE_NAME[v] || v));
      refreshTelemetry();
    });

    $("swCore").addEventListener("change", async function () {
      const v = $("swCore").checked ? "1" : "0";
      for (const k of ["RAM_TWEAK", "CPU_TWEAK", "GPU_TWEAK", "CAM_TWEAK", "DTS_AUTO", "EMMC_OPT"]) {
        await setCfg(k, v);
      }
      await reapply();
      lastEdit = Date.now();
      toast("Otomasi sistem " + (v === "1" ? "aktif" : "mati"));
    });

    $("swChargeAuto").addEventListener("change", async function () {
      const v = $("swChargeAuto").checked ? "1" : "0";
      await setCfg("AUTO_ON_PLUG", v);
      await setCfg("HZ_60_CHARGE", v);
      await setCfg("KILL_BG_CHARGE", v);
      await reapply();
      lastEdit = Date.now();
      toast("Mode cas otomatis " + (v === "1" ? "aktif" : "mati"));
    });

    [
      ["swTherm", "THERMAL_GUARD"],
      ["swGameAuto", "GAME_AUTO"],
      ["swNet", "NET_AUTO"]
    ].forEach(function (p) {
      $(p[0]).addEventListener("change", async function () {
        await setCfg(p[1], $(p[0]).checked ? "1" : "0");
        await reapply();
        lastEdit = Date.now();
        toast("Disimpan");
      });
    });

    $("swOverride").addEventListener("change", async function () {
      const el = $("swOverride");
      if (el.checked) {
        const ok = await askConfirm(
          "Override status termal hanya mengubah status yang dilihat aplikasi, bukan throttling kernel/SoC.\n\n" +
          "Risiko: perangkat bisa lebih panas dan baterai lebih boros. Proteksi Suhu tetap melepas override di atas batas suhu baterai.\n\nAktifkan?");
        if (!ok) { el.checked = false; return; }
        if (!$("swTherm").checked) {
          await setCfg("THERMAL_GUARD", "1");
          $("swTherm").checked = true;
        }
      }
      await setCfg("THERMAL_OVERRIDE", el.checked ? "1" : "0");
      await reapply();
      lastEdit = Date.now();
      toast("Disimpan");
    });

    $("selSafeTemp").addEventListener("change", async function () {
      await setCfg("MAX_SAFE_TEMP", $("selSafeTemp").value);
      toast("Batas suhu " + $("selSafeTemp").value + "°C");
    });

    $("selDns").addEventListener("change", async function () {
      const v = $("selDns").value;
      $("dnsCustomRow").style.display = v === "custom" ? "flex" : "none";
      if (v === "custom") return;
      await setCfg("NET_DNS", v);
      await applyDns();
    });

    $("btnDnsApply").addEventListener("click", async function () {
      const h = $("inpDnsHost").value.trim().toLowerCase();
      if (!/^(?!-)[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(h) || h.length > 253) { toast("Host tidak valid"); return; }
      if (!(await setCfg("NET_DNS_HOST", h))) return;
      if (!(await setCfg("NET_DNS", "custom"))) return;
      await applyDns();
    });

    [
      ["selGameScale", "GAME_DOWNSCALE"], ["selGameFps", "GAME_FPS"]
    ].forEach(function (p) {
      $(p[0]).addEventListener("change", async function () {
        await setCfg(p[1], $(p[0]).value);
        toast("Game API disimpan");
      });
    });

    $("btnEmmcBoost").addEventListener("click", function () {
      withBusy($("btnEmmcBoost"), async function () {
        const r = await sh(D + " emmc_boost");
        if (r.out.indexOf("EMMC_BOOST_RUNNING") !== -1) toast("TRIM & Dex masih berjalan (cek tab Log)");
        else toast(r.out.indexOf("EMMC_BOOST_STARTED") !== -1 ? "TRIM & Dex berjalan (cek tab Audit & Log)" : (r.out || "Gagal"));
      });
    });

    document.querySelectorAll(".em-nav").forEach(function (b) {
      b.addEventListener("click", async function () {
        const item = b.getAttribute("data-item");
        toast("Membuka " + item + "...");
        const r = await sh(D + " emode_nav '" + item + "' 'DEBUG&LOG'", 40);
        if (r.out.indexOf("NOT_FOUND") !== -1) toast("Menu tidak ditemukan di Engineer Mode");
      });
    });

    document.querySelectorAll(".disp-pre").forEach(function (b) {
      b.addEventListener("click", async function () {
        toast("Menerapkan layar...");
        const r = await sh(D + " disp " + b.getAttribute("data-pre"), 40);
        toast(r.out.indexOf("DISP_APPLIED") !== -1 ? "Layar diterapkan" : (r.out || "Gagal"));
        lastEdit = 0;
        refreshTelemetry();
      });
    });

    document.querySelectorAll(".disp-hz").forEach(function (b) {
      b.addEventListener("click", async function () {
        const r = await sh(D + " hz " + b.getAttribute("data-hz"));
        toast(r.out.indexOf("HZ_APPLIED") !== -1 ? "Refresh rate diatur" : (r.out || "Gagal"));
        refreshTelemetry();
      });
    });

    let appRows = [];
    function renderApps() {
      const q = $("inpFilter").value.trim().toLowerCase();
      const box = $("gamesBox");
      box.innerHTML = appRows.filter(function (r) { return !q || r.pkg.toLowerCase().indexOf(q) !== -1; }).map(function (r) {
        return '<div class="audit-row"><span class="lbl">' + esc(r.pkg) + '</span><input type="checkbox" class="toggle g-chk" data-pkg="' + esc(r.pkg) + '" ' + (r.g ? "checked" : "") + ' /></div>';
      }).join("") || "Tidak ada paket.";
      box.querySelectorAll(".g-chk").forEach(function (chk) {
        chk.addEventListener("change", async function () {
          const pkg = chk.getAttribute("data-pkg");
          const r = await sh(D + " game " + pkg + " " + (chk.checked ? "add" : "del"));
          if (r.out.indexOf("OK") !== 0) { toast(r.out || "Gagal"); chk.checked = !chk.checked; return; }
          appRows.forEach(function (x) { if (x.pkg === pkg) x.g = chk.checked; });
          refreshTelemetry();
        });
      });
    }

    $("btnLoadApps").addEventListener("click", async function () {
      const box = $("gamesBox");
      if (box.style.display === "flex") { box.style.display = "none"; $("inpFilter").style.display = "none"; return; }
      box.style.display = "flex";
      $("inpFilter").style.display = "block";
      box.textContent = "Memuat daftar aplikasi...";
      const res = await sh(D + " apps", 40);
      appRows = String(res.out || "").split(/\r?\n/).filter(Boolean).map(function (ln) {
        const p = ln.split("|");
        return { pkg: p[0], g: p[1] === "1" };
      });
      renderApps();
    });
    $("inpFilter").addEventListener("input", renderApps);

    $("btnRefreshAudit").addEventListener("click", refreshAudit);
    $("btnCopyLog").addEventListener("click", async function () {
      try { await copyText($("logBox").textContent || ""); toast("Log disalin"); } catch (e) { toast("Gagal menyalin"); }
    });
    $("btnClearLog").addEventListener("click", async function () {
      await sh(D + " clear_logs");
      $("logBox").textContent = "Log dihapus.";
    });
  }

  async function tick() {
    if (polling || !liveEnabled || document.hidden) return;
    polling = true;
    try {
      await refreshTelemetry();
      if (activeTab === "auditlog") await refreshLogs();
    } finally { polling = false; }
  }

  bindEvents();
  polling = true;
  refreshTelemetry().finally(function () { polling = false; });
  setInterval(tick, 4000);
})();
