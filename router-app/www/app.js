const $ = (selector, root = document) => root.querySelector(selector);
const $$ = (selector, root = document) => [...root.querySelectorAll(selector)];
const state = { view: 'overview', data: null, error: '', search: '', packageCategory: 'all', logTopic:'all', logLevel: 'all', logSource: 'all', processSort: 'cpuPercent', processPage: 1, portSearch: '', portProtocol: 'all', portScope: 'all', portPage: 1, busy: false, refreshing: false, catalog: null, catalogQuery: '', catalogCategory: 'popular', catalogBusy: false, catalogError: '', catalogRequest: 0, webHealth: null, networkInfo: null, history: [], audit: [], disclosures: {} };
const views = {
  overview: ['Обзор', 'Обзор системы', 'Ресурсы роутера, состояние приложений и ближайшие задачи обслуживания.'],
  apps: ['Сервисы', 'Приложения и процессы', 'Управляйте установленными службами, смотрите порты и загрузку каждого процесса.'],
  ports: ['Порты', 'Открытые порты', 'Прослушивающие TCP- и UDP-порты, адреса привязки и процессы.'],
  packages: ['Entware', 'Пакеты и обновления', 'Проверяйте версии и устанавливайте выбранные обновления вручную.'],
  network: ['Сеть', 'Сеть и DNS', 'Доступность сайтов, DNS, подключённые устройства и маршруты.'],
  history: ['История', 'Ресурсы во времени', 'Краткая история CPU, памяти, температуры и сетевой нагрузки.'],
  files: ['Файлы USB', 'Файлы накопителя', 'Просмотр и работа с файлами подключённых USB-накопителей.'],
  maintenance: ['Обслуживание', 'Обслуживание', 'Настройки Telegram, резервные копии и журнал действий.'],
  logs: ['Журнал', 'Журналы служб', 'Системные события KeeneticOS и доступные журналы Entware.'],
};
const serviceLogSources = {
  xkeen: ['XKeen', 'Mihomo', 'XRay'], zapret2: ['Zapret2'], 'xkeen-ui': ['XKeen UI'],
  'z2r-ui': ['Z2R'], cron: ['Entware cron'], ssh: ['SSH'], validator: ['Z2R Validator'],
  'entware-httpd': ['Entware HTTPD'], ttyd: ['ttyd'], monitor: ['Keenetic Control'],
};
const longApiActions = new Set(['release-versions', 'release-check', 'z2r-maintenance', 'backup-export', 'backup-restore', 'availability-run', 'opkg-update', 'package-install', 'package-upgrade', 'package-remove', 'xkeen-update', 'service', 'dns-setting']);
const serviceGroupMeta = [
  { key: 'Прокси', id: 'proxy', name: 'Прокси', description: 'Маршрутизация соединений через Mihomo.', icon: '⌁' },
  { key: 'Сеть', id: 'filtering', name: 'Фильтрация', description: 'Zapret2 и проверка сетевых стратегий.', icon: '⌘' },
  { key: 'Панели', id: 'panels', name: 'Веб-панели', description: 'Интерфейсы управления установленными приложениями.', icon: '▧' },
  { key: 'Планировщик', id: 'scheduler', name: 'Расписание', description: 'Фоновые задачи Entware и приложений.', icon: '◷' },
  { key: 'Доступ', id: 'access', name: 'Доступ', description: 'Подключение к командной строке роутера.', icon: '⌑' },
  { key: 'Безопасность', id: 'terminal', name: 'Терминал', description: 'Дополнительные службы удалённого доступа.', icon: '▣' },
  { key: 'Entware', id: 'entware', name: 'Entware-службы', description: 'Установленные пакеты с автозапуском.', icon: '▤' },
];
const serviceFunctions = {
  xkeen: 'Прокси · Mihomo', zapret2: 'Фильтрация трафика', validator: 'Проверка стратегий',
  'xkeen-ui': 'Управление прокси', 'z2r-ui': 'Стратегии Zapret2', cron: 'Фоновые задачи',
  ssh: 'Удалённая командная строка', 'entware-httpd': 'Веб-службы Entware', ttyd: 'Веб-терминал',
  monitor: 'Мониторинг роутера',
};
let lastCpu = null;
let lastNetwork = null;
let panelRelease = null;
let panelReleaseBusy = false;
let panelReleaseError = '';
let previousServiceMenu = null;
let lastHistorySampleAt = 0;
let lastHistoryReadAt = 0;
let historyLoading = false;
let historyStatus = { enabled: false, cronRunning: false };
const fileState = { volumes: [], volume: '', path: '', entries: [], loading: false, error: '', editor: null, page: 1, total: 0, query: '', sort: 'name', storage: null, restore: null };
let networkProbe = null;
let availability = null;
let availabilityDraft = null;
let cronJobs = null;
let cronResults = {};
let cronError = '';
let cronDraft = { schedule: '', command: '' };
const componentChecks = {};

function esc(value = '') { return String(value).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c])); }
function fmtBytes(value = 0) {
  if (value < 1024) return `${value.toFixed(0)} Б/с`;
  if (value < 1024 ** 2) return `${(value / 1024).toFixed(1)} КБ/с`;
  return `${(value / 1024 ** 2).toFixed(1)} МБ/с`;
}
function fmtDuration(seconds = 0) {
  const days = Math.floor(seconds / 86400);
  const hours = Math.floor(seconds % 86400 / 3600);
  const minutes = Math.floor(seconds % 3600 / 60);
  return days ? `${days} дн. ${hours} ч.` : hours ? `${hours} ч. ${minutes} мин.` : `${minutes} мин.`;
}
function fmtAge(seconds = 0) {
  if (seconds < 60) return 'только что';
  if (seconds < 3600) return `${Math.floor(seconds / 60)} мин. назад`;
  const hours = Math.floor(seconds / 3600);
  return hours < 48 ? `${hours} ч. назад` : `${Math.floor(hours / 24)} дн. назад`;
}
function fmtClock(date = new Date()) { return date.toLocaleTimeString('ru-RU', { hour: '2-digit', minute: '2-digit', second: '2-digit' }); }
function showToast(message, error = false) {
  const toast = $('#toast');
  toast.textContent = message;
  toast.classList.toggle('error', error);
  toast.classList.add('show');
  clearTimeout(showToast.timer);
  showToast.timer = setTimeout(() => toast.classList.remove('show'), 4600);
}
function parseCpu(raw = '') {
  const line = raw.split(/\r?\n/).find((item) => item.startsWith('cpu '));
  if (!line) return null;
  const fields = line.trim().split(/\s+/).slice(1, 9).map(Number);
  const idle = fields[3] + (fields[4] || 0);
  const total = fields.reduce((sum, value) => sum + value, 0);
  if(fields.length<4 || !fields.every(Number.isFinite))return null;
  if (!lastCpu) { lastCpu = { idle, total }; return null; }
  const dt = total - lastCpu.total;
  const di = idle - lastCpu.idle;
  lastCpu = { idle, total };
  return dt > 0 && di>=0 && di<=dt ? Math.round((1 - di / dt) * 100) : null;
}
function parseMemory(raw = '') {
  const values = Object.fromEntries(raw.split(/\r?\n/).map((line) => {
    const m = line.match(/^([^:]+):\s+(\d+)/); return m ? [m[1], Number(m[2])] : null;
  }).filter(Boolean));
  const total = values.MemTotal || 0;
  const available = values.MemAvailable ?? Math.max(0, (values.MemFree || 0) + (values.Buffers || 0) + (values.Cached || 0));
  const swapTotal = values.SwapTotal || 0; const swapFree = values.SwapFree || 0;
  return { totalMb: Math.round(total / 1024), availableMb: Math.round(available / 1024), usedPercent: total ? Math.round((1 - available / total) * 100) : 0, swapTotalMb: Math.round(swapTotal / 1024), swapUsedMb: Math.round((swapTotal - swapFree) / 1024) };
}
function parseDisk(raw = '') {
  const row = raw.split(/\r?\n/).filter(Boolean).at(-1)?.trim().split(/\s+/);
  if (!row || row.length < 6) return null;
  return { device: row[0], totalMb: Math.round(Number(row[1]) / 1024), usedMb: Math.round(Number(row[2]) / 1024), freeMb: Math.round(Number(row[3]) / 1024), usedPercent: Number.parseInt(row[4], 10) || 0, mount: '/opt', backingMount: row[5] };
}
function parseNetwork(raw = '', now = Date.now()) {
  const counters = {};
  for (const line of raw.split(/\r?\n/).slice(2)) {
    const m = line.match(/^\s*([^:]+):\s*(.*)$/); if (!m) continue;
    const v = m[2].trim().split(/\s+/).map(Number);
    counters[m[1].trim()] = { rx: v[0] || 0, tx: v[8] || 0 };
  }
  const rates = {};
  if (lastNetwork) {
    const seconds = Math.max(1, (now - lastNetwork.at) / 1000);
    for (const [name, item] of Object.entries(counters)) {
      const old = lastNetwork.counters[name];
      if (old && item.rx >= old.rx && item.tx >= old.tx) rates[name] = { rxBps: Math.round((item.rx - old.rx) / seconds), txBps: Math.round((item.tx - old.tx) / seconds) };
    }
  }
  lastNetwork = { at: now, counters };
  return { counters, rates };
}
const recentLogWindowSeconds = 24 * 60 * 60;
const logMonthNumbers = Object.fromEntries('Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split(' ').map((month, index) => [month.toLowerCase(), index]));
Object.assign(logMonthNumbers, Object.fromEntries('янв фев мар апр май июн июл авг сен окт ноя дек'.split(' ').map((month, index) => [month, index])));
function eventTime(item,data){
  const stamp=String(item.message||'').match(/^(?:time="|\[)?(\d{4}-\d\d-\d\d[T ]\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:?\d\d))(?=["\]\s]|$)/);
  const primary=item.time;
  if(stamp && (!primary||primary==='—'||String(primary).slice(0,19)===stamp[1].slice(0,19)))return parseLogEpoch(stamp[1],data);
  return parseLogEpoch(primary,data);
}
function parseLogEpoch(value, data) {
  const text = String(value || '').trim();
  const now = Number(data.now);
  if (!text || !Number.isFinite(now)) return null;
  const zone = / ([+-])(\d{2}):?(\d{2})$/.exec(data.time || '');
  const offset = zone ? (Number(zone[2]) * 60 + Number(zone[3])) * (zone[1] === '-' ? -1 : 1) : -new Date(now * 1000).getTimezoneOffset();
  const localEpoch = (year, month, day, hour, minute, second, ms = 0, zoneMinutes=offset) => {
    const utc=Date.UTC(year,month,day,hour,minute,second,ms);
    const check=new Date(utc);
    if(check.getUTCFullYear()!==year||check.getUTCMonth()!==month||check.getUTCDate()!==day||
       hour>23||minute>59||second>59)return NaN;
    return utc/1000-zoneMinutes*60;
  };
  let timestamp = NaN;
  const syslog = text.match(/^([A-Za-zА-Яа-я]{3})\s+(\d{1,2})\s+(\d{2}):(\d{2}):(\d{2})$/);
  if (syslog) {
    const month = logMonthNumbers[syslog[1].toLowerCase()];
    if (month == null) return null;
    const currentYear = new Date((now + offset * 60) * 1000).getUTCFullYear();
    const values = syslog.slice(2).map(Number);
    timestamp = localEpoch(currentYear, month, ...values);
    if (timestamp > now + 6 * 60 * 60) timestamp = localEpoch(currentYear - 1, month, ...values);
  } else {
    const dateTime=text.match(/^(\d{4})[/-](\d{1,2})[/-](\d{1,2})[ T](\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?(?:\s*(Z|([+-])(\d{2}):?(\d{2})))?$/);
    if(dateTime){
      const [,year,month,day,hour,minute,second,frac='',tz,sign,zh,zm]=dateTime;
      if(+zh>23||+zm>59)return null;
      const zoneMinutes=!tz?offset:tz==='Z'?0:(+zh*60 + +zm)*(sign==='-'?-1:1);
      timestamp=localEpoch(+year,month-1,+day,+hour,+minute,+second,Number(frac.slice(0,3).padEnd(3,'0')),zoneMinutes);
    }else{
      const relative=text.match(/^T\+\s*\[?\s*(\d+(?:\.\d+)?)\]?$/i);
      const uptime=Number(data.uptimeSeconds);
      if(relative&&Number.isFinite(uptime)&&uptime>0&&+relative[1]<=uptime+60)timestamp=now-uptime+Number(relative[1]);
    }
  }
  return Number.isFinite(timestamp) && Math.abs(timestamp)<8.64e12 && timestamp <= now + 300 ? timestamp : null;
}
function recentProblemLogs(data) {
  const cutoff = Number(data.now) - recentLogWindowSeconds;
  return data.logs.filter((item) => ['C', 'E', 'W'].includes(item.level)).map((item) => ({ item, timestamp: eventTime(item, data) }))
    .filter((entry) => entry.timestamp != null && entry.timestamp >= cutoff)
    .sort((a, b) => b.timestamp - a.timestamp).map((entry) => entry.item);
}
function buildAlerts(data) {
  const alerts = [];
  if (data.upgradeCheckOk === false) alerts.push({ id:'opkg-check', level: 'warning', title: 'Проверка обновлений Entware недоступна', detail: 'Обновите списки Entware и повторите проверку.' });
  const problemLogs = data.problemLogs;
  const incidents = [
    [/Discovery::Arp::Explorer:.*network conflict/i, 'Конфликт IPv4 в локальной сети', 'warning'],
    [/Dns::Route::EventSink:.*system failed/i, 'Сбой DNS-маршрута KeeneticOS', 'error'],
    [/MemoryPressureWatcher:.*high memory pressure/i, 'KeeneticOS зарегистрировал нагрузку на память', 'warning'],
    [/obsolete unauthenticated loopback RCI access/i, 'Локальное приложение обращалось к RCI без токена', 'warning'],
  ];
  for (const [pattern, title, level] of incidents) {
    const last = problemLogs.find(item => ['KeeneticOS','DNS','DHCP','UPnP','SMB','OpenConnect'].includes(item.source) && pattern.test(item.message));
    if (last) alerts.push({level, title, detail:`${last.time} · ${last.message}`});
  }
  const dhcp = problemLogs.filter((item) => /NDM feedback failed|Dhcp::Pool:.*system failed/i.test(item.message));
  if (dhcp.length) alerts.push({ id: 'dhcp-store', level: 'error', title: 'Ошибки DHCP в журнале Keenetic', detail: `В последних записях ${dhcp.length} сообщений о сбоях при очистке DHCP-аренд.` });
  const oom = problemLogs.some((item) => item.source === 'Ядро' && /out of memory|oom-kill|killed process/i.test(item.message));
  if (oom) alerts.push({ id: 'kernel-oom', level: 'error', title: 'Ядро сообщало о нехватке памяти', detail: 'В кольцевом журнале ядра найдено событие OOM или принудительное завершение процесса. Откройте журнал, чтобы проверить время и процесс.' });
  if (/beta/i.test(`${data.firmwareTitle} ${data.firmware}`)) alerts.push({ id: 'firmware-beta', level: 'info', title: 'Установлена бета-версия KeeneticOS', detail: `${data.firmwareTitle || data.firmware}. Обновление KeeneticOS выполняется из системного интерфейса.` });
  if (data.disk && data.disk.freeMb < 1024) alerts.push({ id: 'disk-space', level: 'warning', title: 'Мало места на Entware', detail: `Свободно ${data.disk.freeMb} МБ на ${data.disk.mount}.` });
  if(data.rss?.warnings.length)alerts.push({id:'rss-growth',level:'warning',title:'Устойчивый рост памяти · '+data.rss.warnings.length,
    detail:data.rss.warnings.slice(0,3).map(p=>`${p.name} (PID ${p.pid}) +${rssMb(p.delta)} за ${p.minutes} мин`).join(' / ')});
  if (data.memory.usedPercent >= 90) alerts.push({ id: 'memory-pressure', level: 'warning', title: 'Высокая загрузка памяти', detail: `Занято ${data.memory.usedPercent}% оперативной памяти.` });
  const confirmed=data.ports?.confirmed||[];
  if(confirmed.length) alerts.push({id:'port-changes',level:'warning',title:'Изменились привязки TCP · '+confirmed.length,
    detail:confirmed.slice(0,3).map(x=>`${bindingKinds[x.kind]} · TCP/${x.port} · ${x.text}`).join(' / ')});
  if(data.ports?.warnings.length) alerts.push({id:'port-growth',level:'warning',title:'Быстрый рост числа портов',detail:data.ports.warnings.slice(0,4).join(' / ')});
  if (data.listeners.some((item) => item.protocol==='TCP' && item.port === 23)) alerts.push({ id: 'telnet-listener', level: 'warning', title: 'Открыт TCP-порт 23', detail: 'Проверьте, нужен ли Telnet и ограничен ли доступ к нему средствами Keenetic.' });
  const wide = [...new Set(data.listeners.filter((item) => /mihomo/i.test(item.process) && ['::', '0.0.0.0'].includes(item.address)).map((item) => item.protocol+'/'+item.port))].sort();
  if (wide.length) alerts.push({ id: 'mihomo-wildcard', level: 'warning', title: 'Порты Mihomo слушают все интерфейсы', detail: `${wide.slice(0, 8).join(', ')}${wide.length > 8 ? ` и ещё ${wide.length - 8}` : ''} привязаны к wildcard-адресу; проверьте правила firewall.` });
  for (const service of data.services.filter((item) => item.custom || item.mode==='pinned' || ['xkeen', 'zapret2', 'xkeen-ui', 'z2r-ui'].includes(item.id))) if (service.status === 'down') alerts.push({ id: `service-${service.id}`, level: 'error', title: `${service.name} недоступен`, detail: service.detail });
  return alerts;
}
// Resolve built-in, package-owned and user-defined cards from a single snapshot.
const profiles={
  standard:{min:0,quick:6,versions:6,help:'Используется интервал обзора этого браузера. Быстрые проверки и версии — раз в 6 часов.'},
  eco:{min:60,quick:12,versions:12,help:'Опрос не чаще минуты. Быстрые проверки и версии — раз в 12 часов.'},
  manual:{min:0,quick:0,versions:0,help:'После загрузки страницы сводка и проверки обновляются по кнопке.'}
};
function resolveRegistry(data){
  let registry=data.registry;
  if(registry!=null&&(!Number.isSafeInteger(registry.revision)||!Object.hasOwn(profiles,registry.profile)||
    !Array.isArray(registry.items)||registry.items.length>64||registry.items.some(i=>typeof i?.id!=='string'||
      (i.port!=null&&(!Number.isInteger(i.port)||i.port<1||i.port>65535))||
      ['name','detail','group','process','scheme','mode'].some(k=>typeof i[k]!=='string')))){
    registry=data.registry={invalid:true};
  }
  const items=Array.isArray(registry?.items)?registry.items:[];
  const overrides=new Map(items.map(item=>[item.id,item]));
  const raw=data.rawServices||data.services;
  data.rawServices=raw;
  data.profile=Object.hasOwn(profiles,registry?.profile)?registry.profile:'standard';
  const base=[...raw];
  const tcp=data.listeners.filter(item=>item.protocol==='TCP');
  for(const item of items){
    if(!item.id.startsWith('custom-')||raw.some(row=>row.id===item.id))continue;
    const running=data.processes.some(p=>p.name===item.process&&!['X','Z'].includes(p.state));
    const ports=[...new Set(tcp.filter(l=>l.process===item.process).map(l=>l.port))];
    const port=item.port||(ports.length===1?ports[0]:null);
    const listening=port&&tcp.some(l=>l.port===port&&l.process===item.process);
    base.push({id:item.id,name:item.name,group:'Другие службы',detail:'Процесс '+item.process,port,
      controllable:false,custom:true,status:running?(!port||listening?'up':'unknown'):'down'});
  }
  data.allServices=base.map(row=>{
    const item=overrides.get(row.id);
    if(!item)return row;
    const port=item.port||row.port;
    const group=serviceGroupMeta.find(g=>g.id===item.group)?.key||(item.group==='other'?'Другие службы':row.group);
    const card={...row,name:item.name||row.name,detail:item.detail||row.detail,group,port,mode:item.mode,edited:true};
    if(port && (item.scheme||item.port)){
      const scheme=['https','http'].includes(item.scheme)?item.scheme:row.href?'http':'';
      card.href=scheme&&location.protocol==='http:'&&location.hostname!=='localhost'?`${scheme}://${location.hostname}:${port}/`:'';
    }
    return card;
  });
  data.services=data.allServices.filter(s=>s.mode!=='hidden');
  return data;
}
function normalize(data) {
  resolveRegistry(data);
  const old=state.data;
  if(old && (Number.parseFloat(data.uptime)<old.uptimeSeconds || data.model!==old.model || data.now<old.now || data.now-old.now>300)){
    lastNetwork=null;lastCpu=null;trendSamples.length=0;
  }
  data.cpuPercent = lastCpu && state.data?.now === data.now ? state.data.cpuPercent : parseCpu(data.cpu);
  data.memory = parseMemory(data.meminfo);
  data.disk = parseDisk(data.disk);
  data.network = lastNetwork && state.data?.now === data.now ? state.data.network : parseNetwork(data.netdev, data.now * 1000);
  data.uptimeSeconds = Number.parseFloat(data.uptime) || 0;
  data.rss=measureRss(data);
  data.ports = portInventory(data);
  sampleTrends(data);
  data.load = (data.load || '').trim().split(/\s+/).slice(0, 3).map(Number);
  data.problemLogs = recentProblemLogs(data);
  data.opkg = opkgStatus(data);
  data.alerts = buildAlerts(data);
  return data;
}
function updateHeader() {
  const data = state.data; const view = views[state.view];
  const delay=effectivePoll();
  $('#pollHint').textContent=delay?`Опрос каждые ${delay} с`:'Ручное обновление';
  $('#pageName').textContent = view[0]; $('#heading').textContent = view[1]; $('#subheading').textContent = view[2]; $('#updatedAt').textContent = data ? fmtClock(new Date(data.now * 1000)) : '—';
  if (data) {
    $('#routerModelShort').textContent = data.model.replace('Keenetic ', '');
    $('#firmwareLabel').textContent = `${data.model} · ${data.firmware}`;
    $('#footerFirmware').textContent = data.firmware;
    $('#packageCount').textContent = data.packages.length;
    $('#appCount').textContent = data.services.length;
    $('#portCount').textContent = data.listeners.length;
    $('#logCount').textContent = data.problemLogs.length;
  }
  if (data && !state.error) {
    $('#sidebarDot').classList.remove('offline'); $('#sidebarDot').classList.add('online');
    $('#connectionState').innerHTML = '<span class="live-dot online"></span><span>Роутер на связи</span>';
  } else {
    $('#connectionState').innerHTML = '<span class="live-dot offline"></span><span>Нет связи</span>';
    $('#sidebarDot').classList.remove('online'); $('#sidebarDot').classList.add('offline');
  }
  $$('.nav-item').forEach((button) => {
    const active = button.dataset.view === state.view;
    button.classList.toggle('active', active);
    if (active) button.setAttribute('aria-current', 'page');
    else button.removeAttribute('aria-current');
  });
  document.body.dataset.page=state.view;
  applyAppearance(preferences.open?dashForm.elements:dashboardPrefs);
  $('#moreViews').classList.toggle('active',!$('.mobile-nav [aria-current]'));
  if(state.view==='apps') renderServiceNavigation(data);
}
function serviceGroups(services = []) {
  const known = serviceGroupMeta.map((group) => ({ ...group, services: services.filter((service) => service.group === group.key) })).filter((group) => group.services.length);
  const other = services.filter((service) => !serviceGroupMeta.some((group) => group.key === service.group));
  if (other.length) known.push({ key: 'other', id: 'other', name: 'Другие службы', description: 'Остальные обнаруженные службы.', icon: '◌', services: other });
  return known;
}
function serviceFunction(service) { return (service.edited&&service.detail) || serviceFunctions[service.id] || service.detail || 'Служба Entware'; }
function renderServiceNavigation(data) {
  const container = $('#serviceSubgroups');
  if (!container) return;
  if (!data) return;
  const signature = JSON.stringify([state.selectedService, data.services.map(({id, name, group, href, status, detail}) => [id, name, group, href, status, detail])]);
  if (previousServiceMenu === signature) return;
  previousServiceMenu = signature;
  const previouslyOpen = new Set($$('details[open]', container).map((item) => item.dataset.serviceGroup));
  container.innerHTML = serviceGroups(data?.services).map((group) => {
    const selected = group.services.some((service) => service.id === state.selectedService);
    const open = selected || previouslyOpen.has(group.id);
    const items = group.services.map((service) => {
      const status = service.status === 'up' ? 'up' : service.status === 'down' ? 'down' : 'unknown';
      const label = `<span class="service-nav-copy"><b>${esc(service.name)}</b><small>${esc(serviceFunction(service))}</small></span><span class="service-nav-status ${status}" title="${service.status === 'up' ? 'Работает' : service.status === 'down' ? 'Остановлен' : 'Статус не определён'}"></span>`;
      return service.href
        ? `<a class="service-nav-link" href="${esc(service.href)}" target="_blank" rel="noopener noreferrer">${label}<span class="service-nav-external">↗</span></a>`
        : `<button class="service-nav-link ${selected && state.selectedService === service.id ? 'active' : ''}" data-service-jump="${esc(service.id)}">${label}</button>`;
    }).join('');
    return `<details class="service-nav-group" data-service-group="${esc(group.id)}" ${open ? 'open' : ''}><summary><span class="service-nav-icon">${group.icon}</span><span>${esc(group.name)}</span><span class="nav-count">${group.services.length}</span><span class="service-nav-chevron">›</span></summary><div class="service-nav-items">${items}</div></details>`;
  }).join('');
}
function severityLabel(level) { return level === 'error' ? 'Ошибка' : level === 'warning' ? 'Внимание' : level === 'info' ? 'Сведения' : 'Готово'; }
function alertMarkup(alert) {
  const id=alert.id||'';
  const action=id.startsWith('service-')?`<button class="text-link" data-service-jump="${esc(id.slice(8))}">К службе →</button>`:
    ['port-changes','port-growth','telnet-listener','mihomo-wildcard'].includes(id)?'<button class="text-link" data-navigate="ports">К портам →</button>':
    id==='rss-growth'?'<button class="text-link" data-fast="processes">Проверить процессы →</button>':
    ['memory-pressure','disk-space'].includes(id)?'<button class="text-link" data-navigate="history">История →</button>':
    id==='firmware-beta'?'':`<button class="text-link" data-navigate="${id==='opkg-check'?'packages':'logs'}">Подробнее →</button>`;
  const icon = alert.level === 'error' ? '!' : alert.level === 'warning' ? '△' : alert.level === 'info' ? 'i' : '✓';
  return `<article class="alert-card ${esc(alert.level)}"><span class="alert-sign">${icon}</span><div class="alert-copy"><b>${esc(alert.title)}</b><p>${esc(alert.detail)}</p>${action}</div></article>`;
}
function bar(value, warningAt = 80) { return `<div class="bar"><span class="${value >= warningAt ? 'warn' : ''}" style="width:${Math.max(0, Math.min(100, value))}%"></span></div>`; }
function serviceStatus(service) { return service.status === 'up' ? '<span class="status-pill">Работает</span>' : service.status === 'down' ? '<span class="status-pill down">Остановлен</span>' : '<span class="status-pill neutral">Статус не определён</span>'; }
function serviceControls(service) {
  if (!service.controllable) return '';
  const boot = service.autostart === 'enabled' ? `<span class="update-note">Автозапуск включён</span><button class="mini-button" data-service="${esc(service.id)}" data-operation="disable" ${state.busy ? 'disabled' : ''}>Отключить автозапуск</button>` : service.autostart === 'disabled' ? `<span class="update-note">Автозапуск отключён</span><button class="mini-button" data-service="${esc(service.id)}" data-operation="enable" ${state.busy ? 'disabled' : ''}>Включить автозапуск</button>` : service.autostart === 'conflict' ? '<span class="update-note">Конфликт скриптов автозапуска</span>' : service.autostart === 'manual' ? '<span class="update-note">Проверьте права и настройки скрипта автозапуска</span>' : '';
  return `<div class="service-actions"><button class="mini-button" data-service="${esc(service.id)}" data-operation="start" ${state.busy || service.status === 'up' ? 'disabled' : ''}>Старт</button><button class="mini-button" data-service="${esc(service.id)}" data-operation="stop" ${state.busy || service.status === 'down' ? 'disabled' : ''}>Стоп</button><button class="mini-button" data-service="${esc(service.id)}" data-operation="restart" ${state.busy ? 'disabled' : ''}>Перезапуск</button></div><div class="service-actions">${boot}</div>`;
}
function serviceMarkup(service, index = 0) {
  const colors = ['green', 'orange', 'blue', 'purple'];
  const href = service.href ? `<a href="${esc(service.href)}" target="_blank" rel="noopener noreferrer">Открыть ↗</a>` : '';
  const packageMeta = service.packageName && service.id !== 'xkeen' ? `<span class="service-package">Entware · ${esc(service.packageName)} ${esc(service.packageVersion || '')}</span>` : '';
  const controls=serviceControls(service);
  const key='controls-'+service.id;
  const actions=state.view==='overview'&&controls?`<details class="control-toggle" data-disclosure-key="${esc(key)}" ${state.disclosures[key]?'open':''}><summary>Управление</summary>${controls}</details>`:controls;
  return `<article class="service-detail ${state.selectedService === service.id ? 'selected' : ''}" id="service-card-${esc(service.id)}"><div class="service-head"><div class="service-symbol ${colors[index % colors.length]}">${glyph(service.href?"external":service.id==="zapret2"?"shield":"network")}</div>${serviceStatus(service)}</div><h3>${esc(service.name)}</h3><p>${service.id === "xkeen" && !service.edited ? "Прокси-клиент" : esc(service.detail)}</p><div class="service-meta"><span>${service.port ? `TCP :${service.port}` : esc(service.group || 'Entware')}</span>${href}</div>${packageMeta}${serviceUpdateMarkup(service)}<div class="control-stack">${actions}</div></article>`;
}
let checkingVersions = '', versionResult = '';
function detected(id) {
  const d=state.data;
  if (id==='keenetic') return true;
  if (d?.allServices?.some(row=>row.id===id&&row.mode==='hidden'))return false;
  if (!d?.integrations) return !d?.services || d.services.some(s=>s.id===id);
  return d.integrations.includes(id);
}
async function checkVersions() {
  if (state.busy || state.refreshing || checkingVersions || Object.values(componentChecks).some(c => c.busy)) return showToast('Дождитесь окончания текущей проверки.');
  state.busy = true;
  const failed = [];
  const checks = [
    ['Entware', () => api('opkg-update', {})],
    ['XKeen', () => api('xkeen-check')],
    ['Zator', () => api('zator-check', null, '&refresh=1')],
    ...versionIds.filter(detected).map(id => [id, async () => {
      try { componentChecks[id] = await api('component-check', null, '&refresh=1&component=' + id); }
      catch (error) { componentChecks[id] = {error:error.message}; throw error; }
    }]),
  ];
  if (panelRelease?.repo) checks.push(['Keenetic Control', async () => {
    await loadPanelRelease(true);
    if (panelReleaseError || panelRelease?.error) throw Error();
  }]);
  try {
    for (const [label,run] of checks) {
      if ((label==="XKeen" || label==="Zator") && !detected(label.toLowerCase())) continue;
      checkingVersions = label;
      if (onVersionPage()) render();
      try { const result = await run(); if (result?.error || result?.checkRequired) failed.push(label); }
      catch { failed.push(label); }
    }
    if(detected("zator")) await loadZ2r();
    await fetchSnapshot(true);
    if (state.error) failed.push('сводка');
    else if (!state.data.opkg.current && !failed.includes('Entware')) failed.push('Entware');
    versionResult = failed.length ? 'Не удалось сверить: ' + failed.join(', ') : 'Проверены настроенные источники · ' + new Date().toLocaleTimeString('ru-RU');
    showToast(versionResult, Boolean(failed.length));
  } finally { checkingVersions = ''; state.busy = false; if (onVersionPage()) render(); }
}
const versionIds = ['keenetic','zapret2','xkeen-ui','mihomo'];
const onVersionPage = () => ['overview','apps'].includes(state.view);
function versionBlock(content) { return `<div class="version-block">${content}</div>`; }
function versionLine(name, installed, latest, changed, hint = '') {
  const label = hint || (changed == null ? 'Нужна проверка' : changed ? 'Обновление' : 'Актуально');
  return `<div class="version-line"><div><b>${esc(name)}</b> ${esc(installed || '—')}${changed && latest ? ` <strong>→ ${esc(latest)}</strong>` : ''}</div><span class="version-state ${changed == null ? 'unknown' : changed ? 'new' : ''}">${esc(label)}</span></div>`;
}
function componentLine(id, name) {
  const c = componentChecks[id];
  if (!c || c.busy || c.error) return versionLine(name,c?.installed,null,null,c?.error ? 'Ошибка сверки' : c?.busy?'Проверяю…':'Не проверено');
  if (id === 'keenetic') {
    const changed = c.installedBuild !== c.latestBuild;
    const builds = changed && c.installed === c.latest;
    return versionLine(name,builds ? c.installedBuild : c.installed,builds ? c.latestBuild : c.latest,changed);
  }
  if (c.channel === 'alpha') return versionLine(name,c.installed,c.latest,c.latest !== c.installed);
  const comparison = compareReleaseVersions(c.installed,c.latest);
  return versionLine(name,c.installed,c.latest,comparison == null ? null : comparison === 1,comparison === -1 ? 'Установлена новее' : '');
}
function firmwareBar() {
  return `<div class="firmware-bar">${componentLine('keenetic','KeeneticOS')}<small>Установка только в интерфейсе Keenetic</small><button class="mini-button" data-component-check="keenetic" ${componentChecks.keenetic?.busy || checkingVersions ? 'disabled' : ''}>Проверить версию</button></div>`;
}
function serviceUpdateMarkup(service) {
  let available = Boolean(service.updateAvailable); let version = service.updateVersion || ''; let mode = service.updateMode || 'opkg';
  const note = text => `<div class="service-update"><span class="update-note">${esc(text)}</span></div>`;
  if(service.custom)return note('Наблюдение по снимку · без управления процессом');
  if (service.id === 'monitor') return note(panelReleaseError || panelRelease?.error ? 'Ошибка проверки выпуска' : !panelRelease?.repo ? 'GitHub Releases не настроен' : panelRelease.available ? 'Доступно ' + panelRelease.latest : panelRelease.latest ? 'Последний выпуск ' + panelRelease.latest : 'Выпуск не проверен');
  if (service.id === 'validator') return note('В составе Zator · отдельного выпуска нет в мониторинге');
  const z = state.data.zatorUpdate || {};
  const zator = web => {
    const installed = web ? z.webInstalled : z.installed;
    const known = (web ? z.installedWebSha : z.installedSha) && z.checkedAt && !z.error && !z.checkRequired && state.data.now - z.checkedAt < 86400;
    return versionLine(web ? 'WebUI' : 'Zator', installed, z.latest, known ? (web ? z.webAvailable : z.available) : null);
  };
  if (service.id === 'zapret2') return versionBlock(componentLine('zapret2','nfqws2') + zator(false) + configLine());
  if (service.id === 'z2r-ui') return versionBlock(zator(true) + '<small>Сверка файлов WebUI по SHA</small>');
  if (service.id === 'xkeen-ui') {
    const ui = componentChecks['xkeen-ui'];
    return versionBlock(componentLine('xkeen-ui','XKeen UI') + (ui?.channel === 'beta' && ui.stable ? `<small>Стабильный выпуск · ${esc(ui.stable)}</small>` : '<small>Стабильный канал</small>'));
  }
  if (service.id === 'xkeen') {
    const release = state.data.xkeenUpdate || {};
    const valid = release.checkedAt && !release.error && state.data.now - release.checkedAt < 86400;
    const core = versionLine('XKeen', service.packageVersion || release.installed, version || release.latest, available || (valid && state.data.opkg.current ? false : null));
    const button = !available ? '' : mode === 'xkeen'
      ? `<button class="mini-button" data-xkeen-update ${state.busy ? 'disabled' : ''}>Обновить XKeen</button>`
      : `<button class="mini-button" data-package="xkeen" data-version="${esc(version)}" ${state.busy ? 'disabled' : ''}>Обновить пакет</button>`;
    return versionBlock(core + componentLine('mihomo','Mihomo') + button);
  }
  if (available) {
    const button = service.id === 'xkeen' && mode === 'xkeen'
      ? `<button class="mini-button upgrade-package" data-xkeen-update ${state.busy ? 'disabled' : ''}>Обновить</button>`
      : `<button class="mini-button upgrade-package" data-package="${esc(service.packageName)}" data-version="${esc(version)}" ${state.busy ? 'disabled' : ''}>Обновить</button>`;
    return `<div class="service-update"><span class="status-pill warn">Доступно ${esc(version || 'обновление')}</span>${button}</div>`;
  }
  if (service.updateTracked) {
    const status = state.data.opkg;
    return `<div class="service-update"><span class="status-pill ${status.current ? '' : 'warn'}">${status.packageLabel}</span></div>`;
  }
  return '<div class="service-update"><span class="update-note">Нет привязки к пакету или источнику релизов</span></div>';
}
// At most 31 minute samples per process. Never retain whole API snapshots here.
const rssOptions=[0,2,4,8,16,32];
const rssPrefKey='kc-rss-mb';
let rssLimit=4;
try {
  const saved=localStorage.getItem(rssPrefKey);
  if(rssOptions.some(n=>String(n)===saved))rssLimit=Number(saved);
} catch {}
let rssSession;
function rssMb(kb){return (kb/1024).toFixed(1)+' МБ';}
function rssGrowing(points){
  const first=points[0],last=points.at(-1);
  if(points.length<6||last.t-first.t<600)return false;
  const delta=last.kb-first.kb;
  if(delta<Math.max(rssLimit*1024,first.kb*.2))return false;
  let increases=0,loss=0,recent=false,biggest=0;
  for(let i=1;i<points.length;i++){
    const step=points[i].kb-points[i-1].kb;
    if(step>=64){
      increases++;biggest=Math.max(biggest,step);
      if(last.t-points[i].t<300)recent=true;
    }else if(step<0)loss-=step;
  }
  return recent&&increases>=4&&loss<=delta*.25&&biggest<=delta*.75;
}
function measureRss(data){
  const now=Number(data.now),uptime=data.uptimeSeconds;
  const result={warnings:[],rows:[],eligible:0};
  if(!rssLimit||!Number.isFinite(now)){rssSession=null;return result;}
  if(!rssSession||rssSession.model!==data.model||rssSession.lan!==data.lanIp||
    uptime<rssSession.uptime||now<rssSession.now||now-rssSession.now>300){
    rssSession={model:data.model,lan:data.lanIp,tracks:new Map()};
  }
  const session=rssSession;
  const eligible=data.processes.filter(p=>Number.isSafeInteger(p.pid)&&p.pid>0&&
    typeof p.start==='string'&&/^\d+$/.test(p.start)&&Number.isFinite(p.rssKb)&&p.rssKb>0&&!['X','Z'].includes(p.state));
  result.eligible=eligible.length;
  if(eligible.length>256)eligible.sort((a,b)=>b.rssKb-a.rssKb||a.pid-b.pid);
  const next=new Map();
  for(const p of eligible.length>256?eligible.slice(0,256):eligible){
    const old=session.tracks.get(p.pid);
    const track=old&&old.start===p.start&&old.name===p.name?old:{start:p.start,name:p.name,points:[]};
    next.set(p.pid,track);
    const points=track.points;
    if(!points.length||now-points.at(-1).t>=60){
      while(points.length&&now-points[0].t>1800)points.shift();
      points.push({t:now,kb:p.rssKb});
      const growing=rssGrowing(points);
      track.warn=!!track.pending&&growing;
      track.pending=growing;
      const first=points[0];
      track.row={name:p.name,pid:p.pid,kb:p.rssKb,base:first.kb,delta:p.rssKb-first.kb,
        minutes:Math.floor((now-first.t)/60),samples:points.length,warn:track.warn,pending:growing};
    }
    if(track.warn)result.warnings.push(track.row);
    result.rows.push(track.row);
  }
  result.warnings.sort((a,b)=>b.delta-a.delta);
  Object.assign(session,{tracks:next,now,uptime});
  return result;
}
function rssTrace(row){
  const points=rssSession.tracks.get(row.pid).points;
  const lo=Math.min(...points.map(p=>p.kb)),hi=Math.max(...points.map(p=>p.kb));
  const start=points[0].t,duration=points.at(-1).t-start;
  if(!duration||hi===lo)return '';
  const line=points.map(p=>`${((p.t-start)*180/duration).toFixed(1)},${(31-(p.kb-lo)*28/(hi-lo)).toFixed(1)}`).join(' ');
  return `<svg class="rss-trace" role="img" aria-label="Минимум ${rssMb(lo)}, максимум ${rssMb(hi)}" viewBox="0 0 180 34" preserveAspectRatio="none">
    <title>${rssMb(lo)} – ${rssMb(hi)}</title><polyline points="${line}" fill="none" stroke="${row.warn?'var(--amber)':'var(--ui)'}" stroke-width="2" vector-effect="non-scaling-stroke"/></svg>`;
}
function rssPanel(rss){
  const growing=rss.rows.filter(r=>r.delta>=64).sort((a,b)=>Number(b.warn)-Number(a.warn)||b.delta-a.delta);
  const minutes=rss.rows.reduce((longest,row)=>Math.max(longest,row.minutes),0);
  const info=!rssLimit?'Наблюдение выключено':!rss.eligible?'Нет данных о запусках процессов':
    `В наблюдении · ${rss.rows.length}${rss.eligible>256?' из '+rss.eligible:''} · до ${minutes} мин${rss.warnings.length?' · сигналов роста · '+rss.warnings.length:''}`;
  return `<section class="panel rss-panel">
    <div class="rss-toolbar"><div><strong>Динамика памяти RSS</strong><p>${info}</p></div>
      <label>Порог роста <select id="rssLimit" class="select-control">${rssOptions.map(n=>`<option value="${n}" ${n===rssLimit?'selected':''}>${n?n+' МБ':'Выключено'}</option>`).join('')}</select></label>
      ${rss.rows.length?'<button class="mini-button" data-rss-reset>Сбросить замеры</button>':''}</div>
    ${rss.rows.length?`<p>${minutes<10?'Для оценки нужно не менее 10 минут. ':''}${!growing.length?'Пока нет прироста от 64 КБ между замерами.':''}</p>
    ${growing.slice(0,5).map(r=>`<div class="rss-row">
      <button type="button" class="text-link" data-rss-pid="${r.pid}">${esc(r.name)} · PID ${r.pid} ↘</button>
      <span>${rssMb(r.base)} → ${rssMb(r.kb)}</span><b>+${rssMb(r.delta)}</b>${rssTrace(r)}
      <span class="${r.warn?'rss-warning':''}">${r.warn?'Устойчивый рост':r.pending?'Нужен ещё замер':r.minutes+' мин'} · замеров ${r.samples}</span></div>`).join('')}
    ${growing.length>5?'<p>Показаны первые пять. Остальные доступны в списке по сортировке «по росту RSS».</p>':''}`:''}
    <details data-disclosure-key="rss-guide" ${state.disclosures['rss-guide']?'open':''}><summary>Как оценить рост памяти</summary>
      <p>Замеры из снимков за последние 30 минут, не чаще раза в минуту. Приоритет у 256 процессов с наибольшим RSS. Пауза более пяти минут или изменение порога сбрасывает замеры. Новый запуск начинает измерения заново.</p>
      <p>Для предупреждения нужны рост не менее 20% и выбранного порога, минимум четыре увеличения от 64 КБ и подтверждение следующим замером. Разовый скачок или стабильное плато не дают сигнала.</p>
      <p>Рост RSS возможен при заполнении кэша. Сравните память после снижения нагрузки и проверьте журнал ядра. Панель не перезапускает процессы по этому признаку.</p>
      <button class="text-link" data-navigate="history">История ресурсов →</button> <button class="text-link" data-source-link="Ядро">Журнал ядра →</button>
    </details></section>`;
}
function restartRss(limit){
  if(limit!=null){
    if(!rssOptions.includes(limit))return;
    rssLimit=limit;
    try{localStorage.setItem(rssPrefKey,String(limit));}catch{showToast('Настройка действует до перезагрузки вкладки.',true);}
  }
  rssSession=null;
  const data=state.data;
  data.rss=measureRss(data);
  data.alerts=buildAlerts(data);
  if(!rssLimit&&state.processSort==='growth')state.processSort='rssKb';
  render();
}
const PROCESS_PAGE_SIZE = 32;
function processResults(data, limit) {
  const query = state.search.trim().toLowerCase();
  const exact=/^#\d+$/.test(query);
  const filtered = data.processes.filter((item) => exact?String(item.pid)===query.slice(1):!query ||
    `${item.name} ${item.pid} ${item.user}`.toLowerCase().includes(query));
  const sort = state.processSort;
  const deltas=sort==='growth'?new Map(data.rss.rows.filter(r=>r.samples>1).map(r=>[r.pid,r.delta])):null;
  const score=p=>deltas?(deltas.get(p.pid)??-Infinity):(p[sort]??-1);
  filtered.sort((a,b)=>score(b)-score(a)||a.pid-b.pid);
  const pageCount = Math.max(1, Math.ceil(filtered.length / limit));
  const paged = state.view === 'apps';
  const page = paged ? Math.min(state.processPage, pageCount) : 1;
  const rows = filtered.slice((page - 1) * limit, page * limit).map((item) => {
    const cpu = item.cpuPercent == null ? '<span>—</span>' : `<span>${item.cpuPercent.toFixed(1)}%</span>${bar(item.cpuPercent, 70)}`;
    return `<tr><td><span class="proc-name">${esc(item.name)}</span></td><td class="mono">${item.pid}</td>
      <td>${esc(item.user)}</td><td class="resource-cell">${cpu}</td>
      <td class="resource-cell"><span>${(item.rssKb / 1024).toFixed(1)} МБ</span>${bar(item.memoryPercent, 15)}${deltas?.has(item.pid)?`<small class="rss-delta">${deltas.get(item.pid)>0?'+':''}${rssMb(deltas.get(item.pid))}</small>`:''}</td>
      <td>${esc(item.state)}</td><td>${item.entware ? '<span class="count-chip">Entware</span>' : '<span class="muted">KeeneticOS</span>'}</td></tr>`;
  }).join('') || '<tr><td class="table-empty" colspan="7">Процессы не найдены.</td></tr>';
  const pagination = paged && pageCount > 1 ? `<nav class="process-pages" aria-label="Страницы процессов">
    <button class="mini-button" data-process-page="${page - 1}" ${page === 1 ? 'disabled' : ''}>Назад</button>
    <span class="count-chip">${page} / ${pageCount}</span>
    <button class="mini-button" data-process-page="${page + 1}" ${page === pageCount ? 'disabled' : ''}>Далее</button>
  </nav>` : '';
  return { rows, pagination, total: filtered.length, page, pageCount };
}
function processTable(data, limit = PROCESS_PAGE_SIZE) {
  const disclosure = state.view === 'apps' && limit === PROCESS_PAGE_SIZE;
  const defer=disclosure&&!state.disclosures.processes&&!state.search;
  const { rows, pagination, total, page } = defer?{rows:'',pagination:'',total:data.processes.length,page:1}:processResults(data, limit);
  const table = `<div class="table-wrap process-table"><table class="data-table"><thead><tr><th>Процесс</th><th>PID</th><th>Пользователь</th><th>CPU</th><th>Память RSS</th><th>Состояние</th><th>Источник</th></tr></thead><tbody id="processRows">${rows}</tbody></table></div><div id="processPages">${pagination}</div>`;
  return `<div class="toolbar process-toolbar"><label class="search-box"><span>⌕</span><input id="processSearch" type="search" placeholder="Найти процесс…" value="${esc(state.search)}"></label><label class="sort-label">Сортировать <select class="select-control" id="processSort"><option value="cpuPercent" ${state.processSort === 'cpuPercent' ? 'selected' : ''}>по CPU</option><option value="rssKb" ${state.processSort === 'rssKb' ? 'selected' : ''}>по памяти</option>${rssLimit?`<option value="growth" ${state.processSort==='growth'?'selected':''}>по росту RSS</option>`:''}</select></label><span class="count-chip">${data.processes.length} процессов</span></div>
    ${disclosure ? `<details class="data-disclosure" data-disclosure-key="processes" ${state.disclosures.processes ? 'open' : ''}><summary><span id="processDisclosureLabel">Показать процессы · ${total}${state.search ? ` · страница ${page}` : ''}</span><span class="disclosure-action">Развернуть</span></summary><div class="disclosure-body">${table}</div></details>` : table}`;
}
function refreshProcessResults() {
  const { rows, pagination, total, page } = processResults(state.data, state.view === 'overview' ? 7 : PROCESS_PAGE_SIZE);
  $('#processRows').innerHTML = rows;
  $('#processPages').innerHTML = pagination;
  const label = $('#processDisclosureLabel');
  if (label) label.textContent = `Показать процессы · ${total}${state.search ? ` · страница ${page}` : ''}`;
}
function opkgStatus(data) {
  const refresh = data.opkgRefresh;
  const indices = new Map(data.indices.map(i => [i.name, i]));
  const sources = data.feeds.map(feed => {
    const index = indices.get(feed.name);
    const failed = refresh?.failedFeeds?.includes(feed.name) && (!index || index.modifiedAt <= refresh.at);
    const label = failed ? 'Ошибка загрузки' : !index ? 'Список отсутствует' : index.ageSeconds > 86400 ? 'Старше суток' : 'Свежий';
    return { ...feed, index, label };
  });
  let label = 'Списки свежие';
  if (!sources.length) label = 'Источники не найдены';
  else if (data.upgradeCheckOk !== true) label = 'Сверка недоступна';
  else if (sources.some(s => s.label === 'Ошибка загрузки') ||
    (refresh?.ok === false && !refresh.failedFeeds?.length && sources.some(s => !s.index || s.index.modifiedAt <= refresh.at))) label = 'Ошибка обновления списков';
  else if (sources.some(s => !s.index)) label = 'Списки неполны';
  else if (sources.some(s => s.label === 'Старше суток')) label = 'Обновите списки';
  const current = label === 'Списки свежие';
  const summary = data.upgradeCheckOk !== true ? 'opkg не смог сверить версии пакетов.' : data.upgrades.length
    ? `По сохранённым спискам доступно обновлений: ${data.upgrades.length}.`
    : current ? 'По свежим спискам обновлений нет.' : 'Для проверки доступных версий обновите списки.';
  return {sources, label, summary, current, packageLabel:current ? 'Актуален' : 'Требует сверки'};
}
function updateSummary(data) {
  const status = data.opkg;
  return `<div class="update-grid"><article class="update-card"><div class="update-title"><span class="update-icon">▤</span><b>Entware / opkg</b><span class="status-pill ${status.current ? '' : 'warn'}">${status.label}</span></div><p>${status.summary}</p><div class="update-actions"><button class="primary-button" data-refresh-opkg ${state.refreshing ? 'disabled' : ''}>${state.refreshing ? 'Обновляю каталог…' : 'Обновить списки и каталог'}</button>${data.upgrades.length ? '<button class="secondary-button" data-navigate="packages">Выбрать обновления</button>' : ''}</div></article></div>`;
}
const prefsKey='kc-dashboard-v1';
const defaultLinks=['health','copies','bot'];
const widgetTitles={resources:'Ресурсы',traffic:'Трафик и порты',trends:'Графики за сеанс',sites:'Доступность сайтов',apps:'Приложения',processes:'Процессы',updates:'Обслуживание и версии',logs:'Свежие события'};
const widgetPresets={standard:Object.keys(widgetTitles),network:['traffic','trends','sites','resources','logs','apps'],minimal:['resources','apps']};
function safeOrder(list){
  return Array.isArray(list)?[...new Set(list.filter(k=>typeof k==='string'&&Object.hasOwn(widgetTitles,k)))]:[];
}
const themeNames={classic:'Тёмная',glass:'Жидкое стекло',winter:'Новогодняя',ocean:'Океан',aurora:'Северное сияние',plum:'Слива',graphite:'Графит',contrast:'Высокий контраст'};
function readDashboardPrefs(){
  let saved;
  try {saved=JSON.parse(localStorage.getItem(prefsKey));} catch {}
  const widgets=safeOrder(saved?.widgets);
  const links=Array.isArray(saved?.links)?[...new Set(saved.links.filter(v=>typeof v==='string'))].slice(0,3):defaultLinks;
  return {links,widgets:widgets.length?widgets:widgetPresets.standard,
    theme:typeof saved?.theme==='string' && Object.hasOwn(themeNames,saved.theme)?saved.theme:'classic',
    tone:['sky','lilac'].includes(saved?.tone)?saved.tone:'mint',
    density:saved?.density==='compact'?'compact':'regular',
    layout:saved?.layout==='single'?'single':'auto',
    nic:typeof saved?.nic==='string'?saved.nic:'',
    poll:[0,20,60,120].includes(saved?.poll)?saved.poll:20,
    services:Array.isArray(saved?.services)?saved.services.filter(id=>typeof id==='string'):null};
}
let dashboardPrefs=readDashboardPrefs();
function overviewServices(services){
  const pinned=services.filter(s=>s.mode==='pinned');
  const rest=services.filter(s=>s.mode!=='pinned');
  return [...pinned,...(dashboardPrefs.services===null?rest.slice(0,Math.max(0,4-pinned.length)):dashboardPrefs.services.map(id=>rest.find(s=>s.id===id)).filter(Boolean))];
}
function resourceCard(title,icon,value,detail,percent,color) {
  const width=Number.isFinite(percent)?Math.max(0,Math.min(100,percent)):0;
  return `<article class="metric-card" style="--accent:${width>=90?'var(--amber)':color}">
    <div class="metric-top">${glyph(icon)}<span>${title}</span></div>
    <strong>${value}</strong>
    ${icon==='clock'?'':`<div class="gauge" aria-hidden="true"><i style="width:${width}%"></i></div>`}
    <div class="metric-foot">${detail}</div></article>`;
}
function selectedTraffic(data,source){
  const rates=data.network.rates;
  if(source && Object.hasOwn(rates,source))return [source,rates[source]];
  if(source && (!data.network.counters||Object.hasOwn(data.network.counters,source)))return null;
  let best=null,peak=-1;
  for(const [name,rate] of Object.entries(rates)){
    const sum=rate.rxBps+rate.txBps;
    if(name!=='lo'&&sum>peak){best=[name,rate];peak=sum;}
  }
  return best;
}
const trendSamples=[];
let trendMinutes=15,trendMode='resources';
function sampleTrends(data){
  if(!dashboardPrefs.widgets.includes('trends'))return;
  const time=Number(data.now);
  const prev=trendSamples.at(-1);
  if(!Number.isFinite(time)||prev?.time===time)return;
  if(prev && (time<prev.time||time-prev.time>300))trendSamples.length=0;
  const [nic,rate]=selectedTraffic(data,dashboardPrefs.nic)||[];
  trendSamples.push({time,nic,cpu:data.cpuPercent,ram:data.memory.totalMb?data.memory.usedPercent:null,
    rx:rate?.rxBps,tx:rate?.txBps});
  while(trendSamples.length>181 || trendSamples[0].time<time-3600)trendSamples.shift();
}
function trendSeries(samples,mode,minutes){
  const last=samples.at(-1);
  if(!last)return [];
  let i=samples.length-1;
  while(i>0 && last.time-samples[i-1].time<=minutes*60 &&
      (mode!=='network'||(last.nic && samples[i-1].nic===last.nic)))i--;
  return samples.slice(i);
}
function trendLine(rows,key,limit){
  const start=rows[0].time, span=rows.at(-1).time-start;
  let path='',join=false;
  for(const row of rows){
    if(!Number.isFinite(row[key])){join=false;continue;}
    const x=600*(row.time-start)/span, y=104-100*Math.min(1,Math.max(0,row[key]/limit));
    path+=(join?'L':'M')+x.toFixed(1)+' '+y.toFixed(1);
    join=true;
  }
  return path;
}
function trendValue(v,net){
  return Number.isFinite(v)?(net?fmtBytes(v):Math.round(v*10)/10+'%'):'—';
}
function trendReading(row,net){
  const values=net?['↓ '+trendValue(row.rx,true),'↑ '+trendValue(row.tx,true)]:
    ['CPU '+trendValue(row.cpu,false),'ОЗУ '+trendValue(row.ram,false)];
  return [new Date(row.time*1000).toLocaleTimeString('ru-RU'),...values].join(' · ');
}
function trendPanel(){
  const net=trendMode==='network';
  const rows=trendSeries(trendSamples,trendMode,trendMinutes);
  const keys=net?['rx','tx']:['cpu','ram'];
  const labels=net?['Приём','Передача']:['CPU','ОЗУ'];
  const fmt=v=>trendValue(v,net);
  const peaks=keys.map(key=>Math.max(...rows.map(r=>r[key]).filter(Number.isFinite)));
  const limit=net?Math.max(1,...peaks):100;
  const clock=t=>new Date(t*1000).toLocaleTimeString('ru-RU');
  const ready=rows.length>1&&keys.some(key=>rows.some((r,i)=>i&&Number.isFinite(r[key])&&Number.isFinite(rows[i-1][key])));
  const last=rows.at(-1);
  return `<section class="panel trend-panel">
    <div class="trend-tools"><h2>Динамика</h2>
      <select class="select-control" aria-label="Показатели графика" id="trendMode">${['resources','network'].map((m,i)=>`<option value="${m}" ${m===trendMode?'selected':''}>${i?'Трафик':'CPU и ОЗУ'}</option>`).join('')}</select>
      <select class="select-control" aria-label="Период графика" id="trendMinutes">${[5,15,60].map(n=>`<option value="${n}" ${n===trendMinutes?'selected':''}>${n} мин</option>`).join('')}</select></div>
    <div class="trend-key">${keys.map((key,i)=>`<span>${labels[i]} · пик <b>${fmt(peaks[i])}</b></span>`).join('')}</div>
    ${ready?`<div class="trend-plot"><svg viewBox="0 0 600 108" preserveAspectRatio="none" role="img" aria-label="${labels.join(' и ')} от нуля до ${fmt(limit)}">
      <path d="M0 4H600M0 54H600M0 104H600" stroke="var(--line)" stroke-dasharray="4 4"/>
      ${keys.map((key,i)=>`<path d="${trendLine(rows,key,limit)}" fill="none" stroke="${i?'var(--amber)':'var(--ui)'}" stroke-width="2" vector-effect="non-scaling-stroke" />`).join('')}</svg><i id="trendMarker" hidden></i></div>
      <div class="trend-axis"><span>${clock(rows[0].time)}</span><span>${net?esc(last.nic):'0–100%'}</span><span>${clock(last.time)}</span></div>
      <label class="trend-inspect"><output id="trendReading">${esc(trendReading(last,net))}</output>
      <input type="range" min="0" max="${rows.length-1}" value="${rows.length-1}" id="trendPoint" aria-label="Снимок на графике" aria-valuetext="${esc(trendReading(last,net))}"></label>`:
      `<p>${net&&!last?.nic?'Нет скорости для выбранного интерфейса.':'Для графика нужны два последовательных измерения.'} ${!dashboardPrefs.poll?'Обновите данные вручную.':''}</p>`}
    </section>`;
}
function overviewGrid(keys,blocks){
  const pairable=new Set(['trends','sites','logs']);
  let second=false;
  return keys.map((key,i)=>{
    const first=!second&&pairable.has(key)&&pairable.has(keys[i+1]);
    const paired=first||second;
    second=first;
    return `<div class="overview-widget${paired?' pairable':''}" data-widget="${key}">${blocks[key]()}</div>`;
  }).join('');
}
function overviewIssues(alerts){
  if(!alerts.length)return '';
  const groups=['error','warning','info'].map(level=>alerts.filter(item=>item.level===level)).filter(g=>g.length);
  const lead=groups[0][0];
  return `<details class="attention issue-center" data-severity="${lead.level}" data-disclosure-key="overview-alerts" ${state.disclosures['overview-alerts']?'open':''}>
    <summary>${groups.map(g=>`<span class="issue-${g[0].level}">${severityLabel(g[0].level)} · ${g.length}</span>`).join(' ')}<b>${esc(lead.title)}</b></summary>
    ${groups.map(g=>`<div class="alert-list">${g.map(alertMarkup).join('')}</div>`).join('')}</details>`;
}
function overview(data) {
  const cpu = data.cpuPercent == null ? 'Сбор…' : `${data.cpuPercent}%`; const mem = `${data.memory.usedPercent}%`;
  const source=dashboardPrefs.nic;
  const missingNic=source&&!Object.hasOwn(data.network.counters,source);
  const traffic=selectedTraffic(data,source);
  const recentLogs = data.problemLogs.slice(0, 5);
  const disk=data.disk, ram=data.memory;
  const rate=traffic?.[1];
  const os=componentChecks.keenetic;
  const showFirmware=!!(os?.installedBuild && os.latestBuild && os.installedBuild!==os.latestBuild && !os.error);
  const blocks={
    resources:()=>`<div class="metric-grid">
    ${resourceCard('Процессор','cpu',cpu,'<span title="Средняя нагрузка за 1, 5 и 15 минут">Нагрузка</span> · '+data.load.map(v=>Number.isFinite(v)?v.toFixed(2):'—').join(' / '),data.cpuPercent,'#50dfb1')}
    ${resourceCard('Память','ram',mem+` <small>из ${ram.totalMb} МБ</small>`,`Доступно ${ram.availableMb} МБ${ram.swapTotalMb?' · Swap '+ram.swapUsedMb+'/'+ram.swapTotalMb+' МБ':''}`,ram.usedPercent,'#77afff')}
    ${resourceCard('Entware','disk',disk?disk.usedPercent+'%':'—',disk?`Свободно ${(disk.freeMb/1024).toFixed(1)} ГБ · ${esc(disk.mount)}`:'Нет данных',disk?.usedPercent,'#bc9aff')}
    ${resourceCard('Время работы','clock',fmtDuration(data.uptimeSeconds),`<button class="text-link" data-navigate="history">История ресурсов →</button>`,null,'#f3be74')}
  </div>`,
    traffic:()=>`<div class="overview-strip">
    <section class="traffic-line"><span>${glyph('network')} ${traffic?esc(traffic[0])+(missingNic?' · авто':''):source?esc(source)+(missingNic?' · нет данных':' · сбор…'):'Трафик'}</span><b>↓ ${rate?fmtBytes(rate.rxBps):'—'}</b><b>↑ ${rate?fmtBytes(rate.txBps):'—'}</b></section>
    <button class="text-link" data-navigate="ports">Порты · ${data.listeners.length} →</button>
  </div>`,
    trends:()=>`<div id="sessionTrends">${trendPanel()}</div>`,
    sites:()=>`<div id="quickSites">${quickSites()}</div>`,
    apps:()=>`<div class="section-head"><div><h2>Установленные приложения</h2><p>${esc(versionResult || "Установленная версия → доступная версия")}</p></div><div class="version-tools"><button class="mini-button" data-versions ${state.busy || state.refreshing ? "disabled" : ""}>${checkingVersions ? "Проверяю · " + esc(checkingVersions) : "Проверить обновления"}</button><button class="text-link" data-navigate="apps">Все службы <span class="arrow">→</span></button></div></div>
  <div class="service-grid">${overviewServices(data.services).map(serviceMarkup).join('')||'<span class="port-note">Нет выбранных служб. Откройте настройки обзора.</span>'}</div>`,
    processes:()=>`<div class="section-head"><div><h2>Топ процессов</h2><p>Текущая загрузка CPU и оперативной памяти</p></div><button class="text-link" data-navigate="apps">Открыть список <span class="arrow">→</span></button></div>
  ${processTable(data, 7)}`,
    updates:()=>`<div class="section-head"><div><h2>Обслуживание</h2><p>Пакеты обновляются только после отдельного подтверждения</p></div></div>${maintenanceStrip()}${showFirmware?"":firmwareBar()}${updateSummary(data)}`,
    logs:()=>`<div class="section-head"><div><h2>Свежие события</h2><p>Ошибки и предупреждения служб за последние 24 часа</p></div><button class="text-link" data-navigate="logs">Весь журнал <span class="arrow">→</span></button></div>
  <section class="panel">${recentLogs.length?fullLogRows(recentLogs):'<div class="empty-state">Ошибок и предупреждений за последние 24 часа нет.</div>'}</section>`
  };
  return `<div class="overview-tools"><nav aria-label="Быстрые действия">
    ${dashboardPrefs.links.filter(k=>Object.hasOwn(fastLinks,k)&&k!=='prefs').map(k=>`<button data-fast="${esc(k)}">${esc(shortcutName(k))}</button>`).join('')}
    </nav><button class="mini-button" data-dashboard aria-haspopup="dialog">Настроить обзор</button></div>
    ${overviewIssues(data.alerts)}
    ${showFirmware?firmwareBar():""}
    <div class="overview-grid ${dashboardPrefs.layout==='single'?'single':''}">${overviewGrid(dashboardPrefs.widgets,blocks)}</div>`;
}
const serviceGuide = {
  xkeen:['XKeen запускает Mihomo. Проверяется процесс ядра, а доступ к сайтам проверяется отдельно.','XKeen · GitHub и opkg. Mihomo · стабильный или alpha-канал.','Mihomo, XKeen UI и системный журнал'],
  zapret2:['nfqws2 обрабатывает трафик. Шаблон Zator и действующая конфигурация сверяются по дате.','Релиз выбранной ветки nfqws2, SHA Zator и дата конфига проверяются отдельно.','/tmp/nfqws2_*.err и системный журнал'],
  'xkeen-ui':['Панель управления прокси. Проверяются владелец порта и ответ HTTP по запросу.','GitHub Releases · стабильная или предварительная версия.','/opt/var/log/xkeen-ui.log'],
  'z2r-ui':['Веб-интерфейс Zator через uhttpd.','Отдельная сверка SHA файлов WebUI в манифесте Zator.','События Z2R и uhttpd'],
  validator:['Проверяет стратегии. Сверяются PID и команда активного скрипта.','В составе Zator.','/tmp/z2r-strategy-validator.log'],
  cron:['crond выполняет расписание. Факт запуска демона не подтверждает успех каждого задания.','BusyBox через opkg.','Системный журнал и результаты отслеживаемых заданий'],
  ssh:['Entware Dropbear. Порт 22 обслуживается отдельно.','dropbear через opkg.','События SSH обоих серверов'],
  'entware-httpd':['Локальный HTTP-сервер Entware. Проверка HTTP доступна ниже.','uhttpd_kn через opkg.','Системный журнал и доступные файлы uhttpd'],
  monitor:['Keenetic Control · uhttpd на 4173. Отдельные задания cron обслуживают Telegram.','GitHub Releases после настройки репозитория.','/tmp/keenetic-monitor/uhttpd.log, telegram.log и журнал действий'],
  ttyd:['Веб-терминал. При отключении процесса журнал может быть пустым.','opkg при наличии пакета ttyd.','События ttyd']
};
const osServices = [
  ['KeeneticOS','ndm','Управление компонентами, политиками и RCI','KeeneticOS'],
  ['DNS','ndnproxy','Разрешение имён · TCP/UDP 53','DNS',53,'UDP'],
  ['DHCP-сервер','ndhcps','UDP 67 и действующие аренды KeeneticOS. Новая выдача определяется по изменению срока аренды.','DHCP',67,'UDP'],
  ['DHCP-клиент','ndhcpc','Получение сетевых параметров · UDP 68','DHCP',68,'UDP'],
  ['Nginx','nginx','Веб-интерфейс и проксирование KeenDNS / CrazeDNS','Nginx'],
  ['SMB','tsmb-server','Согласование версии SMB без входа. Права на папку проверяются с клиентского ПК.','SMB'],
  ['OpenConnect','ocserv-main','Проверка TLS и формы входа на роутере. При наличии туннелей учитывается двусторонний трафик.','OpenConnect'],
  ['SSH KeeneticOS','dropbear','Управление роутером · TCP 22','SSH',22,'TCP'],
  ['Telnet','telnetd','Командная строка · TCP 23','Telnet',23,'TCP'],
  ['UPnP','miniupnpd','Обнаружение шлюза и автоматическое создание правил','UPnP',1900,'UDP'],
  ['mDNS','avahi-daemon','Обнаружение локальных устройств · UDP 5353','mDNS',5353,'UDP'],
  ['Анализ трафика','ntced','Классификация приложений и трафика','KeeneticOS'],
  ['Wi-Fi','bndstrg','Управление переходом клиентов между диапазонами','KeeneticOS']
];
function serviceDirectory(data) {
  function links(sources) {
    return sources.map(source=>`<button class="mini-button" data-source-link="${esc(source)}">${esc(source)} · ${data.logs.filter(l=>l.source===source).length}</button>`).join('');
  }
  const system=osServices.map(([title,process,desc,source,port,proto])=>{
    const running=data.processes.some(p=>p.name===process && !['Z','X'].includes(p.state));
    const socket=!port || data.listeners.some(l=>l.process===process && l.port===port && l.protocol===proto);
    return `<article><b>${esc(title)}</b> <span class="status-pill ${running && socket?'':'warn'}">${!running?'Не обнаружен':!socket?'Нет порта':port?'Порт открыт':'Запущен'}</span><p>${esc(desc)}</p><code>${esc(process)}</code><div>${links([source])}</div></article>`;
  }).join('');
  const apps=data.services.map(item=>{
    const info=serviceGuide[item.id] || [item.detail,item.packageName?'Через opkg · '+item.packageName:'Источник версии не определён','Системный журнал'];
    const logs=serviceLogSources[item.id] || ['KeeneticOS'];
    return `<article><b>${esc(item.name)}</b><p>${esc(info[0])}</p><p>${esc(info[1])}</p><p>Журналы · ${esc(info[2])}</p><div>${links(item.id==='monitor'?[...logs,'Telegram Bot']:logs)}</div></article>`;
  }).join('');
  return `<details class="data-disclosure" data-disclosure-key="os-health" ${state.disclosures['os-health']?'open':''}><summary>Службы KeeneticOS · ${osServices.length}</summary><div class="disclosure-body"><p class="port-note">Обновляются в составе KeeneticOS. Проверяем процессы и указанные порты по текущему снимку. Отсутствие необязательной службы допустимо. Числа рядом с журналами показывают записи в текущей выборке.</p><div class="svc-directory">${system}</div></div></details>
  <details class="data-disclosure" data-disclosure-key="service-guide" ${state.disclosures['service-guide']?'open':''}><summary>Как работают и обновляются службы Entware · журналы</summary><div class="disclosure-body svc-directory">${apps}</div></details>`;
}
function appsView(data) {
  const groups = serviceGroups(data.services);
  const groupedCards = groups.map((group) => {
    const key = `service-group:${group.id}`;
    const selected = Boolean(state.selectedService && group.services.some((service) => service.id === state.selectedService));
    const open = state.disclosures[key] ?? selected;
    return `<details class="service-group-section data-disclosure" id="service-group-${esc(group.id)}" data-disclosure-key="${esc(key)}" ${open ? 'open' : ''}><summary><span class="service-group-heading"><b>${esc(group.name)}</b><small>${esc(group.description)}</small></span><span class="count-chip">${group.services.length} ${group.services.length===1?"служба":group.services.length<5?"службы":"служб"}</span><span class="disclosure-action">Развернуть</span></summary><div class="disclosure-body"><div class="service-detail-grid">${group.services.map(serviceMarkup).join('')}</div></div></details>`;
  }).join('');
  const tcpCount = data.ports.tcp;
  const udpCount = data.ports.udp;
  const health = state.webHealth || [];
  const healthRows = health.length ? health.map(item => {
    const code = String(item.statusCode);
    const label = {'000':'Нет ответа', '401':'Требуется вход · HTTP 401', '403':'Доступ запрещён · HTTP 403', '405':'HEAD отключён · HTTP 405'}[code] || `HTTP ${code}`;
    const style = ['401','403','405'].includes(code) ? 'warn' : item.up ? '' : 'down';
    return `<tr><td>${esc(item.name)}</td><td class="mono">:${item.port}</td><td><span class="status-pill ${style}">${esc(label)}</span></td><td>${item.elapsedMs} мс</td></tr>`;
  }).join('') : '<tr><td class="table-empty" colspan="4">Проверка ещё не выполнялась.</td></tr>';
  return `<nav class="jump-list" aria-label="В разделе сервисов"><button data-scroll="scheduleBlock">Расписание</button><button data-scroll="healthBlock">Мониторинг</button><button data-scroll="versionBlock">Версии</button><button data-scroll="webBlock">Веб-панели</button><button data-scroll="processBlock">Процессы</button></nav>
    <div class="section-head"><div><h2>Установленные службы</h2><p>${esc(versionResult || 'Сверка списков opkg и релизов GitHub без установки обновлений.')}</p></div><div class="site-tools"><button class="mini-button" data-registry>Приложения и опрос</button><button class="mini-button" data-rescan>Найти службы</button><button class="secondary-button" data-versions ${state.busy || state.refreshing ? 'disabled' : ''}>${checkingVersions ? 'Проверяю · ' + esc(checkingVersions) : 'Проверить обновления'}</button></div></div>
    ${groupedCards||'<p class="port-note">Нет обнаруженных служб Entware.</p>'}
    ${serviceDirectory(data)}
    <div id="scheduleBlock">${cronMarkup(data)}</div>
    <div id="healthBlock">${availabilityMarkup()}</div>
    <div id="versionBlock">${firmwareBar()}${componentMarkup()}</div>
    <div class="section-head" id="webBlock"><div><h2>Доступность веб-панелей</h2><p>Локальные HTTP-проверки с самого роутера, без внешнего запроса.</p></div><button class="secondary-button" data-web-health ${state.busy ? 'disabled' : ''}>Проверить сейчас</button></div>
    <section class="panel"><div class="table-wrap"><table class="data-table"><thead><tr><th>Панель</th><th>Порт</th><th>Ответ</th><th>Время</th></tr></thead><tbody>${healthRows}</tbody></table></div><p class="port-note">Проверяются Entware HTTPD, XKeen UI и Z2R. Запрос HEAD не меняет настройки и не загружает страницы целиком.</p></section>
    <div class="section-head"><div><h2>Открытые порты</h2><p>${tcpCount} TCP · ${udpCount} UDP · привязанные сокеты</p></div><button class="text-link" data-navigate="ports">Все порты <span class="arrow">→</span></button></div>
    <div class="section-head" id="processBlock"><div><h2>Процессы</h2><p>CPU за интервал между замерами. RSS — физическая память процесса.</p></div></div>
    ${rssPanel(data.rss)}${processTable(data)}`;
}
function availabilityMarkup() {
  if (!availabilityDraft) return '<section class="panel"><h2>Наблюдение за службами</h2><p>Загрузка настроек…</p></section>';
  const d = availabilityDraft, states = availability?.states || [], events = availability?.events || [];
  const ids=["ndm","dns","dhcp","dhcpc","nginx","smb","vpn","ssh-os","telnet","upnp","mdns","ntce","wifi"];
  const names = Object.fromEntries([...(state.data.allServices||state.data.services).filter(x=>Object.hasOwn(serviceGuide,x.id)||x.id.startsWith("entware-S")).map(x=>[x.id,x.name]),...osServices.map(([name],i)=>[ids[i],name])]);
  names.vpn='VPN · сервер и туннели';
  const capable=['monitor','xkeen','zapret2','xkeen-ui','z2r-ui'];
  const now=Date.now()/1000;
  const fresh=item=>item.checkedAt>0&&now-item.checkedAt<=720&&now>=item.checkedAt-120;
  const excluded=id=>d.observeOnly?.includes(id);
  const known=states.filter(x=>d.services.includes(x.service));
  const active=known.filter(x=>x.incident&&fresh(x));
  const optional=active.filter(x=>['vpn','ntce'].includes(x.service)&&x.failures>=3);
  const review=optional.length?`<div class="event-overview"><p>После переноса проверьте, нужны ли эти службы на новом роутере. Установленный компонент может быть выключен.</p>
    <div class="event-topics">${optional.map(x=>`<button class="mini-button" data-review-service="${x.service}">Исключить из наблюдения · ${esc(names[x.service])}</button>`).join('')}</div>
    <p>Изменения вступят в силу после сохранения настроек наблюдения. Сами службы останутся без изменений.</p></div>`:'';
  const hints={
    dns:'Сверьте ответы UDP и TCP в разделе «Сеть» и ошибки DoH в журнале.',
    dhcp:'Проверьте пул адресов, аренды и состояние DHCP в интерфейсе роутера.',
    vpn:'Сверьте состояние включённых VPN-интерфейсов и порт сервера OpenConnect. Локальная проверка не подтверждает доступ снаружи.',
    ntce:'Проверьте, включён ли анализ трафика. Если он не используется, снимите отметку в списке наблюдения и сохраните настройки.',
    smb:'Проверьте доступность USB, настройку общего доступа и TCP 445.',
    xkeen:'Проверьте процесс Mihomo, контроллер и журнал запуска.',
    zapret2:'Проверьте процесс nfqws2 и привязку очереди NFQUEUE.',
    monitor:'Проверьте ответ API на порту 4173 и журнал панели.',
    cron:'Проверьте crond. Пока он остановлен, плановые проверки могут не выполняться.'
  };
  const diagnosis=active.map(item=>{
    const id=item.service, tries=(item.tries||[]).filter(t=>now-t<3600);
    const retry=Math.max((item.lastRestart||0)+900,tries.length>=3?Math.min(...tries)+3600:0);
    const mode=!capable.includes(id)||!d.autoRestart||excluded(id)?'Только наблюдение':
      item.blocked>=3?'Три попытки не помогли. Исправьте причину и запустите проверку.':
      !availability.cronRunning||!availability.scheduled?'Проверьте расписание cron':
      retry>now?'Следующая попытка возможна после '+fmtClock(new Date(retry*1000)):
      'Плановая проверка оценит возможность запуска';
    const hint=hints[id]||(/HTTP|TCP/.test(item.detail)?'Сверьте порт, процесс и журнал веб-службы.':'Проверьте состояние процесса и журнал службы.');
    return `<article><b>${esc(names[id]||id)}</b><small>${esc(item.detail)} · ${item.failures||2} проверок подряд</small><p>${hint}</p><small>${esc(mode)}</small></article>`;
  }).join('');
  const staleCount=known.filter(item=>!fresh(item)).length;
  const limits=capable.filter(id=>names[id]&&d.services.includes(id)).map(id=>`<label class="backup-option"><input type="checkbox" data-recovery-id="${id}" ${excluded(id)?'':'checked'}><span>${esc(names[id])}</span></label>`).join('');
  const services = Object.entries(names).map(([id, name]) => {
    const item = states.find((value) => value.service === id);
    const enabled = d.services.includes(id);
    const stale = item && !fresh(item);
    const label = !enabled?'Выключено':!item?'Ожидает проверки':stale?'Данные устарели':item.status==='up'?'Проверка пройдена':item.status==='paused'?'Пауза':item.incident?'Сбой':'Требуется подтверждение';
    const detail = enabled && item ? `${item.detail} · ${fmtClock(new Date(item.checkedAt*1000))}${item.downSince&&!stale?' · простой '+fmtDuration(Math.max(0,Date.now()/1000-item.downSince)):''}${item.restartTotal?' · запусков '+item.restartTotal:''}` : '';
    return `<label class="backup-option"><input type="checkbox" data-availability-service="${esc(id)}" ${enabled?'checked':''}><span><b>${esc(name)}${id.startsWith('entware-S')?' · только процесс':''}</b><small class="${enabled && item?.incident?'health-warning':''}">${label}${detail?' · '+esc(detail):''}</small></span></label>`;
  }).join('');
  const incidents=active.map(x=>esc(names[x.service]||x.service));
  const log = groupIncidents(events).slice(0,20).map(row=>{
    const result=row.end==='paused'?'Пауза':row.end==='auto'?'Восстановлено автоматически':row.end==='up'?'Восстановлено':
      active.some(x=>x.service===row.id&&(!row.since||row.since===x.downSince))?'Сбой':'Нет подтверждения восстановления';
    const duration=row.end&&row.since&&row.time>=row.since?' · '+Math.ceil((row.time-row.since)/60)+' мин':'';
    const attempts=row.count?' · попыток '+row.count+(row.code?' · код запуска '+row.code:''):'';
    return `<div class="log-item"><span class="log-time">${esc(new Date(row.time*1000).toLocaleString('ru-RU'))}</span><span class="log-message">${esc(names[row.id]||row.id)} · ${esc(result+duration+attempts)}${row.detail?' · '+esc(row.detail):''}</span></div>`;
  }).join('');
  return `<div class="section-head"><div><h2>Наблюдение за службами</h2><p>Проверка каждые пять минут через cron</p></div><button class="secondary-button" data-availability-run>Проверить сейчас</button></div><section class="panel">${review}<p class="port-note">Cron ${availability?.cronRunning ? 'работает' : 'остановлен'} · расписание ${availability?.scheduled ? 'включено' : 'выключено'}. Остановленные из панели службы приостановлены до ручного запуска.</p>${staleCount?`<p class="warn">Устаревшие результаты · ${staleCount}. Проверьте расписание или выполните проверку вручную.</p>`:''}${diagnosis?`<div class="incident-cards">${diagnosis}</div>`:''}<details class="data-disclosure" data-disclosure-key="health-list" ${state.disclosures['health-list']?'open':''}><summary>Проверки служб · выбрано ${d.services.length}${incidents.length?' · сбой у '+incidents.join(', '):''}</summary><label class="backup-option"><input id="forceOptional" type="checkbox" ${d.forceOptional?'checked':''}><span>Строго проверять OpenConnect и анализ трафика<small>Только для отмеченных служб. В этом режиме VPN проверяет именно сервер OpenConnect.</small></span></label><div class="backup-actions health-list">${services}</div></details><p class="port-note">Для VPN автоматически учитываются включённые туннели и сервер OpenConnect. Компонент без активной настройки остаётся на паузе. Протокольные проверки OpenConnect и SMB выполняются каждый час и по кнопке. После ошибки повтор через пять минут. DHCP использует данные существующих аренд. Процесс или порт подтверждает только локальный запуск. Сбои и восстановление приходят в Telegram при включённых уведомлениях в разделе «Обслуживание».</p><label class="backup-option"><input id="availabilityRestart" type="checkbox" ${d.autoRestart ? 'checked' : ''}><span><b>Восстанавливать поддерживаемые службы</b><small>Запуск остановленных поддерживаемых приложений. Системные службы только наблюдаются. После двух неудачных проверок, не чаще раза в 15 минут и не более трёх раз в час. После трёх неудачных попыток подряд запуск приостанавливается до успешной проверки. Службы с выключенным автозапуском пропускаются.</small></span></label>${d.autoRestart&&limits?`<fieldset class="recovery-choices"><legend>Разрешить восстановление</legend>${limits}<p class="port-note">Снимите отметку, чтобы оставить только наблюдение и уведомления.</p></fieldset>`:''}<label class="backup-option"><input id="availabilityNetwork" type="checkbox" ${d.network ? 'checked' : ''}><span><b>Сохранять историю связи</b><small>Проверка шлюза и указанного IPv4-адреса.</small></span></label><label>IPv4 <input id="availabilityTarget" class="select-control" value="${esc(d.target)}"></label><div class="update-actions"><button class="primary-button" data-availability-save>Сохранить настройки</button></div><details class="data-disclosure" data-disclosure-key="availability-log" ${state.disclosures['availability-log'] ? 'open' : ''}><summary>История инцидентов и восстановления</summary><div class="disclosure-body"><div class="log-list">${log || 'Событий пока нет.'}</div></div></details><p class="port-note">История ограничена 2016 записями на USB. Автоматический сброс сетевого интерфейса не выполняется.</p></section>`;
}
function groupIncidents(events){
  const rows=[],open=new Map();
  for(const item of [...events].reverse()){
    if(!['service','restart'].includes(item.type)||typeof item.service!=='string')continue;
    const id=item.service, down=item.type==='service'&&item.status==='down';
    let row=open.get(id);
    if(!row||down||(item.since&&row.since&&item.since!==row.since)){
      row={id,since:item.since||(down?item.time:0),count:0};
      open.set(id,row);rows.push(row);
    }
    row.time=item.time;
    if(down)row.detail=item.detail;
    else if(item.type==='restart'){
      row.count++;row.code=item.code;
      if(item.result==='up')row.end='auto';
    }else if(['paused','up'].includes(item.status))row.end=item.status;
    if(row.end)open.delete(id);
  }
  return rows.sort((a,b)=>b.time-a.time);
}
let lastAvailability=0, availabilityRequest=null;
async function loadAvailability(resetDraft = true,reuse=false) {
  try {
    if(!reuse || !availability || Date.now()-lastAvailability>20000){
      if(!availabilityRequest) availabilityRequest=api('availability-status').finally(()=>{availabilityRequest=null;});
      availability=await availabilityRequest;
      lastAvailability=Date.now();
    }
    if (resetDraft || !availabilityDraft) availabilityDraft = { ...availability.config, services: [...availability.config.services] }; if (state.view === 'apps' || state.view === 'network') render(); }
  catch (error) { showToast(`Мониторинг: ${error.message}`, true); }
}
async function saveAvailability() {
  if (!availabilityDraft) return;
  if (availabilityDraft.autoRestart && !window.confirm('Разрешить восстановление поддерживаемых служб?')) return;
  const services=availabilityDraft.services.filter(id=>!id.startsWith('entware-S')||(state.data.allServices||state.data.services).some(x=>x.id===id));
  try { await api('availability-config', {...availabilityDraft,services}); await loadAvailability(); showToast('Настройки мониторинга сохранены.'); }
  catch (error) { showToast(`Мониторинг: ${error.message}`, true); }
}
async function runAvailability() {
  try { await api('availability-run', {}); await loadAvailability(false); showToast('Проверка выполнена.'); }
  catch (error) { showToast(`Мониторинг: ${error.message}`, true); }
}
function cronMarkup(data) {
  const service = data.services.find((item) => item.id === 'cron');
  const status = service?.status === 'up' ? 'Планировщик работает' : service?.status === 'down' ? 'Планировщик остановлен' : 'Состояние планировщика неизвестно';
  const rows = cronJobs === null ? '<div class="empty-state">Список ещё не загружен.</div>' : cronJobs.length ? `<div class="log-list">${cronJobs.map((row) => {
    let tracking = '';
    if (row.job) {
      const result = cronResults[row.job];
      const last = result ? `Последнее завершение ${checkedTime(result.finishedAt)} · ${result.exitCode === 0 ? 'успешно' : 'код ' + result.exitCode} · ${result.duration} с` : 'Результата запуска пока нет';
      const duplicates = cronJobs.filter(item => item.job === row.job).length > 1;
      tracking = `<small>${esc(last)} · учёт ${row.tracked ? 'включён' : 'выключен'}</small>${duplicates ? '<small>Команда встречается несколько раз.</small>' : `<button class="mini-button" data-cron-track="${esc(row.job)}" data-enable="${!row.tracked}" ${state.busy ? 'disabled' : ''}>${row.tracked ? 'Выключить' : 'Включить'} учёт</button>`}`;
    }
    return `<div class="log-item"><div class="log-message">${esc(row.line)}${tracking ? `<div>${tracking}</div>` : ''}</div></div>`;
  }).join('')}</div>` : '<div class="empty-state">Заданий нет.</div>';
  return `<div class="section-head"><div><h2>Расписание cron</h2><p>${esc(status)}</p></div><button class="secondary-button" data-cron-load>Обновить</button></div><section class="panel"><p class="port-note">Расписание использует время роутера. Показаны строки root crontab Entware; комментарии и настройки окружения сохраняются.</p>${cronError ? `<p class="update-hint">${esc(cronError)}</p>` : ''}<details class="data-disclosure" data-disclosure-key="cron" ${state.disclosures.cron ? 'open' : ''}><summary><span>Задания cron · ${cronJobs?.length ?? '—'}</span><span class="disclosure-action">Развернуть</span></summary><div class="disclosure-body">${rows}<div class="toolbar"><label>Расписание <input id="cronSchedule" class="select-control" placeholder="0 3 * * *" value="${esc(cronDraft.schedule)}"></label><label>Команда <input id="cronCommand" class="select-control" placeholder="/opt/bin/команда" value="${esc(cronDraft.command)}"></label><button class="primary-button" data-cron-add ${state.busy ? 'disabled' : ''}>Добавить задание</button></div><p class="port-note">Пять полей: минута, час, день месяца, месяц, день недели. Команда выполняется от root.</p></div></details></section>`;
}
function compareReleaseVersions(installed, latest) {
  const parse = (value) => String(value).match(/^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$/);
  const suffix = /^(.*-snat)(\d+)$/;
  const left = suffix.exec(installed), right = suffix.exec(latest);
  if (left && right && left[1] === right[1]) return Math.sign(+right[2] - +left[2]);
  const a = parse(installed), b = parse(latest);
  if (!a || !b) return null;
  for (let i = 1; i <= 3; i++) if (+a[i] !== +b[i]) return +b[i] > +a[i] ? 1 : -1;
  if (!a[4] || !b[4]) return a[4] === b[4] ? 0 : a[4] ? 1 : -1;
  const x = a[4].split('.'), y = b[4].split('.');
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    if (x[i] === undefined || y[i] === undefined) return x[i] === undefined ? 1 : -1;
    if (x[i] === y[i]) continue;
    const xn = /^\d+$/.test(x[i]), yn = /^\d+$/.test(y[i]);
    return xn && yn ? (+y[i] > +x[i] ? 1 : -1) : xn !== yn ? (xn ? 1 : -1) : (y[i] > x[i] ? 1 : -1);
  }
  return 0;
}
function componentMarkup() {
  if (!detected("xkeen-ui") && !detected("mihomo")) return "";
  const card = (id, name, link) => {
    if (!detected(id)) return "";
    const item = componentChecks[id];
    const comparison = item?.latest ? compareReleaseVersions(item.installed, item.latest) : null;
    const channel = item?.channel === 'alpha' ? 'alpha-канал' : item?.channel === 'beta' ? 'включая бета-версии' : 'стабильный канал';
    const status = item?.channel === 'alpha' ? (item.installed === item.latest ? 'актуален' : 'доступна другая alpha-сборка') : comparison === 1 ? 'доступна более новая версия' : comparison === 0 ? 'актуален' : comparison === -1 ? 'установленная версия новее' : 'сравните версии вручную';
    const details = !item ? 'Проверка ещё не выполнялась' : item.busy ? 'Проверяю…' : item.error ? `Ошибка проверки: ${esc(item.error)}` : `Установлено ${esc(item.installed)} · релиз ${esc(item.latest)} · ${channel} · ${status}`;
    return `<article class="update-card"><div class="update-title"><div><b>${name}</b><small>${details}</small></div></div><div class="update-actions"><button class="secondary-button" data-component-check="${id}" ${item?.busy || checkingVersions ? 'disabled' : ''}>Проверить выпуск</button><a class="text-link" href="${link}" target="_blank" rel="noopener noreferrer">Релизы ↗</a></div></article>`;
  };
  return `<div class="section-head"><div><h2>Версии компонентов</h2><p>Проверка релизов GitHub по запросу</p></div></div><div class="update-grid">${card('mihomo', 'Mihomo', 'https://github.com/MetaCubeX/mihomo/releases')}${card('xkeen-ui', 'XKeen UI', 'https://github.com/zxc-rv/XKeen-UI/releases')}</div>`;
}
async function loadCron() {
  try {
    const data = await api('cron-list', null, '&details=1');
    cronJobs = Array.isArray(data) ? data.map(line => ({line})) : data.rows;
    cronResults = data.results || {}; cronError = '';
  }
  catch (error) { cronError = error.message; }
  if (state.view === 'apps') render();
}
async function setCronTracking(button) {
  if (state.busy) return;
  const enabled = button.dataset.enable === 'true';
  state.busy = true; render();
  try {
    await api('cron-track', {job:button.dataset.cronTrack, enabled});
    showToast(enabled ? 'Результат появится после выполнения по расписанию.' : 'Исходная команда cron восстановлена.');
  } catch (error) { showToast(error.message, true); }
  finally { state.busy = false; await loadCron(); }
}
async function addCron() {
  const schedule = cronDraft.schedule.trim(), command = cronDraft.command.trim();
  if (!schedule || !command) return showToast('Заполните расписание и команду.', true);
  if (!window.confirm(`Добавить задание cron от root?\n\n${schedule} ${command}`)) return;
  state.busy = true;
  try { await api('cron-add', { schedule, command }); cronDraft = { schedule: '', command: '' }; showToast('Задание добавлено.'); await loadCron(); }
  catch (error) { showToast(`Cron: ${error.message}`, true); }
  finally { state.busy = false; if (state.view === 'apps') render(); }
}
async function checkComponent(id, automatic = false) {
  if (!versionIds.includes(id) || componentChecks[id]?.busy || checkingVersions) return;
  const old = componentChecks[id];
  componentChecks[id] = { installed:old?.installed, busy:true };
  if (!automatic && onVersionPage()) render();
  try { componentChecks[id] = await api('component-check', null, `&component=${id}${automatic ? '' : '&refresh=1'}`); }
  catch (error) { componentChecks[id] = { installed:old?.installed, error:error.message, failedAt:Date.now() }; }
  if (onVersionPage()) render();
}
let checkingBackground = false;
async function loadVersions() {
  if (checkingBackground || checkingVersions || document.hidden) return;
  checkingBackground = true;
  try {
    for (const id of versionIds.filter(detected)) {
      const row = componentChecks[id];
      if (row?.checkedAt && state.data.now - row.checkedAt < profiles[state.data.profile].versions*3600 || row?.failedAt && Date.now() - row.failedAt < 300000) continue;
      await checkComponent(id,true);
    }
  } finally { checkingBackground = false; }
}
const PORT_PAGE_SIZE = 40;
// Keep only bounded summaries between snapshots. A PID change alone is not a new binding.
let portSession;
const bindingKinds={
  wider:'Расширение привязки',owner:'Смена программы',wide:'Новые на всех интерфейсах',
  moved:'Смена адреса',added:'Появились',gone:'Исчезли',unknown:'Уточнение владельца'
};
function bindingParts(name){
  const [protocol,address,port,...tail]=name.split(' · ');
  const owner=tail.join(' · ');
  if(!['TCP','UDP'].includes(protocol)||!address||!/^\d{1,5}$/.test(port)||+port>65535||!owner)return null;
  const family=address.includes(':')?6:address==='*'?0:4;
  return {name,protocol,address,port,owner,family,known:!['—','-','undefined','null'].includes(owner),scope:portScope(address)};
}
function bindingAddress(row){
  if(row.scope==='wildcard')return 'Все интерфейсы'+(row.family?' IPv'+row.family:'')+' ('+row.address+')';
  return row.scope==='loopback'?'Только роутер ('+row.address+')':row.address;
}
function bindingChanges(base,live){
  if(base===live)return [];
  const added=[],removed=[],changes=[];
  for(const name of live)if(!base.has(name))added.push(bindingParts(name));
  for(const name of base)if(!live.has(name))removed.push(bindingParts(name));
  if(!added.length&&!removed.length)return changes;
  const emit=(kind,old,cur)=>{
    const row=cur||old;
    changes.push({kind,protocol:row.protocol,port:row.port,
      text:old&&cur?kind==='owner'||kind==='unknown'?`${bindingAddress(cur)} · ${old.owner} → ${cur.owner}`:
        `${cur.owner} · ${bindingAddress(old)} → ${bindingAddress(cur)}`:`${row.owner} · ${bindingAddress(row)}`});
  };
  // Match unambiguous replacements only. Shared endpoints can have multiple owners.
  function pair(key,match){
    const unique=rows=>{
      const map=new Map();
      for(const row of rows)if(row&&!row.used){
        const id=key(row);map.set(id,map.has(id)?null:row);
      }
      return map;
    };
    const previous=unique(removed);
    for(const [id,cur] of unique(added)){
      const old=previous.get(id);
      if(!cur||!old)continue;
      const kind=match(old,cur);
      if(kind){old.used=cur.used=true;emit(kind,old,cur);}
    }
  }
  pair(r=>[r.protocol,r.port,r.address].join('/'),(old,cur)=>old.known&&cur.known?'owner':'unknown');
  pair(r=>[r.protocol,r.port,r.family,r.owner].join('/'),(old,cur)=>{
    if(!cur.known||!cur.family)return null;
    if((cur.scope==='wildcard'&&old.scope!=='wildcard')||(old.scope==='loopback'&&cur.scope!=='loopback'))return 'wider';
    return 'moved';
  });
  for(const cur of added)if(cur&&!cur.used)emit(cur.scope==='wildcard'?'wide':'added',null,cur);
  for(const old of removed)if(old&&!old.used)emit('gone',old,null);
  return changes;
}
function bindingEvents(session,base,bindings,now){
  let unchanged=false;
  if(session.now!==now){
    const delta=session.last?bindingChanges(session.last,bindings):[];
    unchanged=!!session.last&&!delta.length;
    if(delta.length){
      session.events.unshift({time:now,count:delta.length,items:delta.slice(0,12)});
      session.events.length=Math.min(24,session.events.length);
    }
    session.last=bindings;
  }
  const changes=unchanged&&session.changes?session.changes:bindingChanges(base,bindings);
  session.changes=changes;
  const review=changes.filter(x=>x.protocol==='TCP'&&['wider','owner','wide'].includes(x.kind));
  if(session.checked!==now){
    const next=new Set();
    session.confirmed=review.filter(x=>{
      const key=JSON.stringify(x);
      next.add(key);
      return session.pending?.has(key);
    });
    session.pending=next;session.checked=now;
  }
  return {changes,events:session.events,confirmed:session.confirmed||[]};
}
function portInventory(data) {
  const identity=JSON.stringify([data.model,data.lanIp]);
  const now=Number(data.now), uptime=data.uptimeSeconds;
  const key='kc.ports.v1.'+identity;
  if (!portSession || identity!==portSession.identity || uptime<portSession.uptime ||
      now<portSession.now || now-portSession.now>300) {
    let saved;
    try { saved=JSON.parse(localStorage.getItem(key)); } catch {}
    const pins=Array.isArray(saved?.pins) && saved.pins.length<=1024 &&
      saved.pins.every(v=>typeof v==='string' && v.length<=256 && bindingParts(v)) && saved.pins.length ? saved.pins : null;
    portSession={identity,key,events:[],history:[],previous:new Set(),pins,date:Number(saved?.date)||0,
      threshold:[5,10,25,50].includes(saved?.threshold)?saved.threshold:10};
  }
  const session=portSession;
  const result={tcp:0,udp:0,wildcard:0,changes:[],warnings:[],threshold:session.threshold};
  const counts=new Map(), bindings=new Set(),tcpPorts=new Set();
  for(const item of data.listeners) {
    const {protocol,address,process,port}=item;
    if(protocol==='TCP'){result.tcp++;tcpPorts.add(port);}else result.udp++;
    if(portScope(address,data.lanIp)==='wildcard') result.wildcard++;
    bindings.add(`${protocol} · ${address} · ${port} · ${process}`);
    if(!process || process==='—' || process==='-') continue;
    const owner=process+' · '+protocol;
    if(!counts.has(owner)) counts.set(owner,new Set());
    counts.get(owner).add(port);
  }
  if(!bindings.size || !Number.isFinite(now)){
    portSession=null;
    return result;
  }
  if(!session.pins){session.first??=bindings;session.started??=now;}
  const base=session.pins?new Set(session.pins):session.first;
  result.pinned=!!session.pins;
  result.date=result.pinned?session.date:session.started;
  result.bindings=bindings;
  Object.assign(result,bindingEvents(session,base,bindings,now));
  const sizes=new Map(Array.from(counts,([owner,ports])=>[owner,ports.size]));
  sizes.set(null,tcpPorts.size);
  session.history=session.history.filter(x=>now-x.now<=900);
  const high=new Set();
  let tcpWarning=false;
  for(const [owner,size] of sizes){
    if(size<session.threshold || !session.history.length) continue;
    const low=Math.min(...session.history.map(x=>x.sizes.get(owner)||0));
    if(size-low<session.threshold) continue;
    high.add(owner);
    if(session.previous.has(owner) && session.now!==now){
      if(owner===null&&tcpWarning)continue;
      if(owner?.endsWith(' · TCP'))tcpWarning=true;
      result.warnings.push(`${owner??'Всего TCP'} · ${low} → ${size}`);
    }
  }
  if(session.now===now) result.warnings=session.warnings||[];
  else {
    session.previous=high;
    session.warnings=result.warnings;
    if(!session.history.length || now-session.history.at(-1).now>=60) session.history.push({now,sizes});
  }
  session.now=now;
  session.uptime=uptime;
  return result;
}
function bindingRow(item,history=false){
  const title=`${item.protocol}/${item.port}`;
  const label=history||item.kind==='gone'?`<b>${title}</b>`:
    `<button type="button" class="text-link" data-binding="${title}" aria-label="Показать ${title} в списке портов">${title} ↘</button>`;
  return `<div class="binding-row">${label}<span>${history?bindingKinds[item.kind]+' · ':''}${esc(item.text)}</span></div>`;
}
function bindingReport(p){
  const buckets=new Map();
  for(const row of p.changes){
    if(!buckets.has(row.kind))buckets.set(row.kind,[]);
    buckets.get(row.kind).push(row);
  }
  return `<div class="binding-report">
    ${p.confirmed.length?`<p class="binding-note">Два снимка подтвердили изменения TCP · ${p.confirmed.length}. Сверьте программу и адрес с настройками службы. Доступ из интернета не проверялся.</p>`:''}
    ${Object.entries(bindingKinds).map(([kind,label])=>{
      const items=buckets.get(kind);
      if(!items)return '';
      const key='binding-'+kind;
      return `<details data-disclosure-key="${key}" ${state.disclosures[key]?'open':''}>
        <summary>${label} · ${items.length}</summary>${items.slice(0,50).map(item=>bindingRow(item)).join('')}
        ${items.length>50?'Показаны первые 50 записей':''}</details>`;
    }).join('')}
    ${p.events.length?`<details data-disclosure-key="binding-history" ${state.disclosures['binding-history']?'open':''}>
      <summary>История сеанса · ${p.events.length}</summary>
      <p>Изменения между соседними снимками, включая те, которые уже отменены. До 24 снимков с изменениями.</p>
      ${p.events.map(event=>`<div class="binding-event"><b>${esc(new Date(event.time*1000).toLocaleString('ru-RU'))} · ${event.count}</b>
      ${event.items.map(item=>bindingRow(item,true)).join('')}${event.count>12?'Показаны первые 12 записей':''}</div>`).join('')}</details>`:''}
  </div>`;
}
function portReview(p) {
  if(!p.bindings) return '<p class="port-note">Нет данных для сравнения портов</p>';
  const total=p.changes.length;
  const canSave=p.bindings.size<=1024&&[...p.bindings].every(v=>v.length<=256&&bindingParts(v));
  return `<section class="panel port-review">
    <div><strong>${total?'Изменения привязок · '+total:'Привязки без изменений'}</strong>
    <p>${p.pinned?'Эталон в браузере':'Первый снимок сеанса'} · ${esc(new Date(p.date*1000).toLocaleString('ru-RU'))}</p></div>
    <div class="port-actions">
      <button class="mini-button" data-port-reference="save" ${canSave?'':'disabled'}>${p.pinned?'Заменить эталон':'Запомнить эталон'}</button>
      ${p.pinned?'<button class="mini-button" data-port-reference="clear">Сбросить</button>':''}
      <label>Порог роста <select class="select-control" id="portGrowth">${[5,10,25,50].map(n=>`<option ${n===p.threshold?'selected':''}>${n}</option>`).join('')}</select></label>
    </div>
    ${canSave?'':'<p>Эталон не помещается в лимит или содержит неполные записи. Сравнение за сеанс доступно.</p>'}
    <p>Рост за 15 минут проверяется по программам и по общему числу разных TCP-портов. Нужны два снимка. Динамические UDP-порты могут быть штатными.</p>
    ${p.warnings.length?`<strong class="port-growth">Быстрый рост · ${esc(p.warnings.join(' / '))}</strong>`:''}
    ${total||p.events.length?bindingReport(p):''}
  </section>`;
}
function changePortReview(action,threshold) {
  const p=state.data.ports;
  if(!p.bindings || !portSession) return;
  if(action && !confirm(action==='save'?'Запомнить текущие привязки в этом браузере?':'Удалить эталон из этого браузера?')) return;
  const session=portSession;
  const pins=action==='save'?[...p.bindings]:action==='clear'?null:session.pins;
  const date=action?state.data.now:session.date;
  try {localStorage.setItem(session.key,JSON.stringify({pins,date,threshold:threshold||session.threshold}));}
  catch {alert('Браузер не разрешил сохранить настройки портов.');render();return;}
  if(action) Object.assign(session,{pins,date,first:null,pending:null,confirmed:[],checked:null});
  if(threshold) Object.assign(session,{threshold,previous:new Set(),warnings:[]});
  state.data.ports=portInventory(state.data);
  state.data.alerts=buildAlerts(state.data);
  render();
}
function portScope(address,lanIp) {
  const host = String(address).replace(/^\[|\]$/g, '').toLowerCase();
  if (['0.0.0.0', '::', '*'].includes(host)) return 'wildcard';
  if (host === '::1' || host.startsWith('127.') || host.startsWith('::ffff:127.')) return 'loopback';
  if (host === (lanIp || location.hostname.toLowerCase())) return 'lan';
  return 'other';
}
function portScopeLabel(scope) {
  return scope === 'wildcard' ? 'Все интерфейсы' : scope === 'loopback' ? 'Только роутер' : scope === 'lan' ? 'LAN роутера' : 'Адрес интерфейса';
}
function portResults(data) {
  const query = state.portSearch.trim().toLowerCase();
  const filtered = data.listeners.filter((item) => {
    const scope = portScope(item.address,data.lanIp);
    return (state.portProtocol === 'all' || item.protocol === state.portProtocol) &&
      (state.portScope === 'all' || scope === state.portScope) &&
      (/^#\d+$/.test(query) ? String(item.port)===query.slice(1) : !query || `${item.address} ${item.port} ${item.protocol} ${item.process} ${item.pid||""} ${portScopeLabel(scope)}`.toLowerCase().includes(query));
  }).sort((a, b) => a.port - b.port || a.protocol.localeCompare(b.protocol) || a.address.localeCompare(b.address));
  const pageCount = Math.max(1, Math.ceil(filtered.length / PORT_PAGE_SIZE));
  state.portPage = Math.min(state.portPage, pageCount);
  const page = state.portPage;
  const rows = filtered.slice((page - 1) * PORT_PAGE_SIZE, page * PORT_PAGE_SIZE).map((item) => {
    const panel = item.protocol === 'TCP' ? data.services.find((service) => service.port === item.port && service.href) : null;
    const link = panel ? `<a class="text-link" href="${esc(panel.href)}" target="_blank" rel="noopener noreferrer">${esc(panel.name)} ↗</a>` : '—';
    return `<tr><td><span class="protocol-pill ${item.protocol.toLowerCase()}">${esc(item.protocol)}</span></td><td class="mono">${item.port}</td><td class="mono">${esc(item.address)}</td><td>${portScopeLabel(portScope(item.address,data.lanIp))}</td><td>${esc(item.process)}${item.pid?' · PID '+esc(item.pid):''}</td><td>${link}</td></tr>`;
  }).join('') || '<tr><td class="table-empty" colspan="6">Порты по этим условиям не найдены.</td></tr>';
  const pagination = pageCount > 1 ? `<nav class="process-pages" aria-label="Страницы списка портов"><button class="mini-button" data-port-page="${page - 1}" ${page === 1 ? 'disabled' : ''}>Назад</button><span class="count-chip">${page} / ${pageCount}</span><button class="mini-button" data-port-page="${page + 1}" ${page === pageCount ? 'disabled' : ''}>Далее</button></nav>` : '';
  return { rows, pagination, total: filtered.length };
}
function portsView(data) {
  const {tcp,udp,wildcard}=data.ports;
  const results = portResults(data);
  return `<div class="metric-grid port-metrics">
    <article class="metric-card"><div class="metric-top"><span>TCP-сокеты</span><span class="metric-icon green">↔</span></div><strong>${tcp}</strong><div class="metric-foot">Ожидают входящее TCP-соединение</div></article>
    <article class="metric-card"><div class="metric-top"><span>UDP-сокеты</span><span class="metric-icon">◌</span></div><strong>${udp}</strong><div class="metric-foot">Включая динамические сокеты служб</div></article>
    <article class="metric-card"><div class="metric-top"><span>Все интерфейсы</span><span class="metric-icon amber">◎</span></div><strong>${wildcard}</strong><div class="metric-foot">Привязаны к wildcard-адресу</div></article>
    <article class="metric-card"><div class="metric-top"><span>Всего записей</span><span class="metric-icon">▤</span></div><strong>${data.listeners.length}</strong><div class="metric-foot">Адрес, протокол и процесс-владелец</div></article>
  </div>
  ${portReview(data.ports)}
  <div class="toolbar port-toolbar"><label class="search-box"><span>⌕</span><input id="portSearch" type="search" autocomplete="off" placeholder="Адрес, #порт, PID или процесс…" value="${esc(state.portSearch)}"></label><div class="toolbar-right"><select class="select-control" id="portProtocol"><option value="all" ${state.portProtocol === 'all' ? 'selected' : ''}>TCP и UDP</option><option value="TCP" ${state.portProtocol === 'TCP' ? 'selected' : ''}>TCP</option><option value="UDP" ${state.portProtocol === 'UDP' ? 'selected' : ''}>UDP</option></select><select class="select-control" id="portScope"><option value="all" ${state.portScope === 'all' ? 'selected' : ''}>Все привязки</option><option value="wildcard" ${state.portScope === 'wildcard' ? 'selected' : ''}>Все интерфейсы</option><option value="lan" ${state.portScope === 'lan' ? 'selected' : ''}>LAN роутера</option><option value="loopback" ${state.portScope === 'loopback' ? 'selected' : ''}>Только роутер</option><option value="other" ${state.portScope === 'other' ? 'selected' : ''}>Другие адреса</option></select><span class="count-chip" id="portResultCount">${results.total} записей</span></div></div>
  <section class="panel"><div class="panel-title"><div><h2>Слушающие порты</h2><p>TCP-соединения в состоянии ожидания и UDP-сокеты</p></div></div><details class="data-disclosure" data-disclosure-key="ports" ${state.disclosures.ports ? 'open' : ''}><summary><span id="portDisclosureLabel">Показать список · ${results.total} записей</span><span class="disclosure-action">Развернуть</span></summary><div class="disclosure-body"><div class="table-wrap port-table"><table class="data-table"><thead><tr><th>Протокол</th><th>Порт</th><th>Адрес</th><th>Привязка</th><th>Процесс</th><th>Панель</th></tr></thead><tbody id="portRows">${results.rows}</tbody></table></div><div id="portPages">${results.pagination}</div></div></details></section>
  <p class="port-note">0.0.0.0 и :: обозначают привязку ко всем интерфейсам роутера. Это само по себе не определяет доступность порта из интернета: её задают маршрутизация и правила KeeneticOS.</p>`;
}
function refreshPortResults() {
  if (!$('#portRows') || !state.data) return;
  const results = portResults(state.data);
  $('#portRows').innerHTML = results.rows;
  $('#portPages').innerHTML = results.pagination;
  $('#portResultCount').textContent = `${results.total} записей`;
  $('#portDisclosureLabel').textContent = `Показать список · ${results.total} записей`;
}
function packageCategory(name) {
  if (/^(xkeen|mihomo|yq_s|zapret|nfqws)/i.test(name)) return 'Прокси и фильтрация';
  if (/^(dropbear|uhttpd|opkg|entware|kmod|xtables|iptables|ipset|conntrack)/i.test(name)) return 'Системные компоненты';
  if (/^(lib|glib|zlib|bash|busybox|coreutils|grep|sed|gzip|bzip|xz|tar|findutils|locales|zoneinfo)/i.test(name)) return 'Библиотеки и база';
  return 'Утилиты';
}
function packageProtected(name) { return /^(opkg|busybox|entware-opt|entware-release|base-files|libc|libgcc|libpthread|libstdcpp|uhttpd_kn|dropbear|jq|curl|tar|iptables|ip6tables|ipset|kmod-|kernel$|keenetic-monitor$)/i.test(name); }
function packageRows(packages, upgrades, query = '', category = 'all') {
  const updateMap = new Map(upgrades.map((item) => [item.name, item]));
  const filtered = packages.filter((item) => `${item.name} ${item.version}`.toLowerCase().includes(query.toLowerCase()) && (category === 'all' || packageCategory(item.name) === category));
  if (!filtered.length) return '<tr><td class="table-empty" colspan="5">Пакеты не найдены.</td></tr>';
  return filtered.map((item) => {
    const update = updateMap.get(item.name);
    const updateButton = update ? `<button class="mini-button upgrade-package" data-package="${esc(item.name)}" data-version="${esc(update.available)}" ${state.busy ? 'disabled' : ''}>Обновить</button>` : '';
    const removeButton = packageProtected(item.name) ? '<span class="muted">Системный</span>' : `<button class="mini-button remove-package" data-remove-package="${esc(item.name)}" ${state.busy ? 'disabled' : ''}>Удалить</button>`;
    return `<tr><td><span class="package-name"><span class="package-mark">▤</span>${esc(item.name)}</span></td><td>${esc(packageCategory(item.name))}</td><td class="mono">${esc(item.version || '—')}</td><td>${update ? `<span class="update-version mono">${esc(update.available)}</span>` : `<span class="muted">${state.data.opkg.packageLabel}</span>`}</td><td><div class="package-row-actions">${updateButton}${removeButton}</div></td></tr>`;
  }).join('');
}
function catalogResultsMarkup() {
  if (state.catalogBusy) return '<div class="catalog-message">Ищу пакеты в сохранённом каталоге Entware…</div>';
  if (state.catalogError) return `<div class="catalog-message error-text">${esc(state.catalogError)}</div>`;
  if (state.catalogQuery.trim().length === 1) return '<div class="catalog-message">Введите ещё хотя бы один символ для поиска.</div>';
  const items = state.catalog?.items || [];
  if (!items.length) return '<div class="catalog-message">Пакеты не найдены. Попробуйте другое название или обновите списки opkg.</div>';
  const cards = items.map((item) => {
    const description = item.description || 'Описание отсутствует в индексе.';
    const version = item.availableVersion || item.version;
    let action = '';
    if (item.installed && item.updateAvailable) action = `<button class="mini-button upgrade-package" data-package="${esc(item.name)}" data-version="${esc(item.availableVersion)}" ${state.busy ? 'disabled' : ''}>Обновить до ${esc(item.availableVersion)}</button>`;
    else if (item.installed) action = `<span class="status-pill">Установлен ${esc(item.installedVersion || '· версия неизвестна')}</span>`;
    else action = `<button class="primary-button install-package" data-install-package="${esc(item.name)}" data-version="${esc(item.version)}" data-feed="${esc(item.feed)}" ${state.busy ? 'disabled' : ''}>Установить</button>`;
    return `<article class="catalog-card"><div class="catalog-card-head"><div><h3>${esc(item.name)}</h3><span class="catalog-version">${esc(version)}</span></div>${item.installed ? '<span class="catalog-installed">УСТАНОВЛЕН</span>' : ''}</div><p>${esc(description)}</p><div class="catalog-card-foot"><span>${esc(item.section)} · ${esc(item.feed)}</span>${action}</div></article>`;
  }).join('');
  const { total, page, pageSize } = state.catalog;
  const pageCount = Math.ceil(total / pageSize);
  const pagination = pageCount > 1 ? `<nav class="catalog-pages" aria-label="Страницы каталога">
    <button class="mini-button" data-catalog-page="${page - 1}" ${page <= 1 ? 'disabled' : ''}>Назад</button>
    <span class="count-chip">${page} / ${pageCount}</span>
    <button class="mini-button" data-catalog-page="${page + 1}" ${page >= pageCount ? 'disabled' : ''}>Далее</button>
  </nav>` : '';
  return `${cards}${pagination}`;
}
function refreshCatalogResults() {
  const results = $('#catalogResults'); const count = $('#catalogCount');
  if (results) results.innerHTML = catalogResultsMarkup();
  if (count) count.textContent = state.catalogBusy ? 'Поиск…' : state.catalogCategory === 'popular' && !state.catalogQuery.trim() ? `${state.catalog?.total || 0} популярных` : `${state.catalog?.total || 0} найдено`;
  const status = $('#catalogStatus');
  if (status) {
    const catalog = state.catalog;
    status.textContent = catalog?.catalogUpdatedAt
      ? `Предзагружено ${catalog.catalogPackageCount} пакетов · обновлено ${fmtAge(Math.max(0, Math.floor(Date.now() / 1000) - catalog.catalogUpdatedAt))}`
      : state.catalogBusy ? 'Подготавливаю кэш из локальных feeds…' : 'Каталог Entware';
  }
}
function catalogSection() {
  const categories = [['popular','Популярные'],['all','Все разделы'],['net','Сеть'],['utils','Утилиты'],['admin','Администрирование'],['base','Система'],['libs','Библиотеки'],['lang','Языки'],['multimedia','Мультимедиа'],['web','Веб-службы'],['kernel','Модули ядра']];
  return `<div class="section-head"><div><h2>Каталог программ Entware</h2><p>Предзагруженный каталог всех настроенных feeds. Ищите по названию и описанию или выбирайте раздел.</p></div><span class="count-chip" id="catalogCount">${state.catalogBusy ? 'Поиск…' : state.catalogCategory === 'popular' && !state.catalogQuery.trim() ? `${state.catalog?.total || 0} популярных` : `${state.catalog?.total || 0} найдено`}</span></div>
    <section class="panel catalog-panel"><div class="toolbar catalog-toolbar"><label class="search-box"><span>⌕</span><input id="packageCatalogSearch" type="search" autocomplete="off" maxlength="80" placeholder="Например: dns, network monitor, tcpdump…" value="${esc(state.catalogQuery)}"></label><select class="select-control catalog-filter" id="catalogCategory">${categories.map(([value,label]) => `<option value="${value}" ${state.catalogCategory === value ? 'selected' : ''}>${label}</option>`).join('')}</select><span class="catalog-source" id="catalogStatus">${state.catalog?.catalogUpdatedAt ? `Предзагружено ${state.catalog.catalogPackageCount} пакетов · обновлено ${fmtAge(Math.max(0, Math.floor(Date.now() / 1000) - state.catalog.catalogUpdatedAt))}` : 'Подготавливаю кэш из локальных feeds…'}</span></div><div class="catalog-results" id="catalogResults">${catalogResultsMarkup()}</div><p class="catalog-warning">Устанавливайте только нужные пакеты: Entware может добавить зависимости и занять место на USB-разделе /opt. После установки службы с init.d-пусковым скриптом появятся в разделе «Службы».</p></section>`;
}
function restartDelay(failures){
  return Math.min(30000,10000 * 2**Math.min(2,failures));
}
let panelInstalling = false, panelResult = '', lastPanelRead = 0;
let versionList=null, selectedVersion='', versionLoading=false;
function versionPicker(r) {
  if (!r?.repo || panelInstalling) return '';
  if (versionList?.repo!==r.repo) return `<button type="button" class="secondary-button" data-versions ${versionLoading || panelReleaseBusy ? 'disabled':''}>${versionLoading?'Загружаю…':'Выбрать другую версию'}</button>`;
  const items=versionList.versions.filter(item=>item.version!==r.version);
  if (!items.length) return '<small>Других стабильных выпусков нет.</small>';
  return `<label>Стабильные выпуски<select class="select-control" id="versionChoice">
    <option value="">Выберите версию</option>
    ${items.map(item=>`<option value="${esc(item.version)}" ${selectedVersion===item.version?'selected':''}>${esc(item.version)} · ${esc(item.date)}</option>`).join('')}
  </select></label>`;
}
async function loadPanelVersions() {
  if (versionLoading || panelInstalling || panelReleaseBusy) return;
  versionLoading=true; panelResult=''; drawPanelRelease();
  try {
    versionList=await api('release-versions',{});
    selectedVersion='';
  } catch(err) { panelResult=err.message; }
  finally { versionLoading=false; drawPanelRelease(); }
}
function lastOutcome(r) {
  const outcome=r?.result;
  const labels={rolledBack:'Установка отменена. Предыдущая версия восстановлена и проверена.',
    recoveryFailed:'Автоматическое восстановление не подтверждено. Проверьте резервную копию и журнал.',
    failed:'Установку не удалось начать. Проверьте журнал и свободное место.'};
  const stage={release:'Выбор релиза',integrity:'Целостность копии',compatibility:'Совместимость и LAN',download:'Загрузка и SHA-256',bundle:'Подготовка архива',backup:'Создание копии',space:'Свободное место на /opt',activate:'Запуск службы',health:'Проверка веб-панели',snapshot:'Проверка данных роутера',schedule:'Настройка расписания'}[outcome?.stage];
  return labels[outcome?.state] ? `${new Date(outcome.at*1000).toLocaleString('ru-RU')} · ${labels[outcome.state]}${stage?' Этап · '+stage:''}` : '';
}
function releaseLabel(r) {
  const title = `Keenetic Control ${r?.version || '—'}${r?.preview?' · RC 1':''}`;
  if (panelInstalling) return `${title} · Установка…`;
  if (r?.available) return `${title} · Доступна ${r.latest}`;
  return title + (panelReleaseError || r?.error ? ' · Ошибка проверки' : ' · Обновления');
}
function panelReleaseMarkup() {
  const r = panelRelease;
  const mode = { off:'Вручную', check:'Ежедневная проверка', apply:'Автоустановка' }[r?.mode] || '—';
  const checked = r?.checkedAt ? new Date(r.checkedAt*1000).toLocaleString('ru-RU') : 'Ещё не проверяли';
  const failed = panelReleaseError || r?.error;
  const detail = panelReleaseError || (r?.error ? 'Не удалось получить выпуск GitHub.' :
    !r ? 'Загрузка…' : !r.repo ? 'Настройте репозиторий в разделе «Обслуживание».' :
    !r.latest ? 'Проверьте наличие обновлений.' : r.available ? `Доступна версия ${r.latest}` :
    r.latest===r.version ? 'Установлена последняя стабильная версия' : `Последний стабильный выпуск · ${r.latest}`);
  const chosen=versionList?.repo===r?.repo && versionList?.versions.some(i=>i.version===selectedVersion) && selectedVersion!==r?.version ? selectedVersion : '';
  const target=chosen || r?.latest;
  const link = r?.repo && target ? `https://github.com/${r.repo.split('/').map(encodeURIComponent).join('/')}/releases/tag/v${encodeURIComponent(target)}` : '';
  return `<strong>Keenetic Control ${esc(r?.version || '—')}${r?.preview?' · RC 1':''}</strong>
    <p>${esc(detail)}</p><small>${esc(r?.repo || 'Локальная установка')} · ${mode}<br>Проверка · ${esc(checked)}</small>
    ${versionPicker(r)}
    ${link ? `<b>Что изменилось в ${esc(target)}</b>
      <div class="notes">${esc(target!==r.latest ? 'Описание выбранной версии доступно по ссылке ниже.' : r.notes?.trim() || 'Описание отсутствует. Откройте выпуск на GitHub.')}</div>
      <a href="${esc(link)}" target="_blank" rel="noopener noreferrer">Полное описание на GitHub ↗</a>` : ''}
    <button class="secondary-button" data-panel-check ${!r?.repo || panelInstalling || panelReleaseBusy ? 'disabled':''}>${panelReleaseBusy?'Проверяю…':'Проверить обновления'}</button>
    ${(chosen || (r?.available && !failed)) && !r?.busy && !versionLoading && !panelInstalling && !panelReleaseBusy ? `<form id="panelInstall">
      <small>Перед заменой панель создаст и проверит резервную копию.</small>
      <button class="primary-button">Установить ${esc(target)}</button></form>` : ''}
    <output role="status">${esc(panelResult || lastOutcome(r))}</output>`;
}
function drawPanelRelease() {
  const button = $('#panelVersion');
  const label = releaseLabel(panelRelease);
  if (button.textContent !== label) button.textContent = label;
  button.classList.toggle('available', Boolean(panelRelease?.available));
  if ($('#releaseDialog').open) $('#panelRelease').innerHTML = panelReleaseMarkup();
}
async function loadPanelRelease(check = false) {
  if (panelReleaseBusy || panelInstalling) return;
  panelReleaseBusy = true;
  panelReleaseError = '';
  lastPanelRead = Date.now();
  if (check) { panelResult=''; selectedVersion=''; versionList=null; drawPanelRelease(); }
  try {
    const next = check ? await api('release-check', {}) : await api('release-status');
    if (next.available && (!panelRelease?.available || next.latest!==panelRelease.latest))
      showToast(`Доступно обновление Keenetic Control · ${next.latest}`);
    panelRelease = next;
  } catch (error) {
    panelReleaseError = error.message;
  } finally {
    panelReleaseBusy = false;
    drawPanelRelease();
  }
}
async function installPanelRelease(event) {
  event.preventDefault();
  const r=panelRelease;
  const switching=Boolean(selectedVersion && versionList?.repo===r?.repo && versionList.versions.some(i=>i.version===selectedVersion));
  if ((!r?.available && !switching) || panelInstalling || panelReleaseBusy || versionLoading || r.busy) return;
  const target=switching ? selectedVersion : r.latest;
  if (target===r.version && !(r.preview===true && !switching && r.available)) return;
  const warning=switching && r.mode==='apply' ? ' При понижении версии останется только проверка обновлений.' : '';
  if (fileState.loading || fileState.editor?.dirty) {
    panelResult='Сначала завершите операции с файлами и сохраните изменения.'; drawPanelRelease(); return;
  }
  if (!confirm(`Обновить Keenetic Control с ${r.version}${r.preview?' RC 1':''} до ${target} из ${r.repo}? Сначала будет проверена резервная копия, затем панель перезапустится.${warning}`)) return;
  panelInstalling=true;
  panelResult='Запускаю обновление…';
  drawPanelRelease();
  try {
    await api(switching?'release-switch':'release-install',{version:target,repo:r.repo});
    panelResult='Выполняется обновление панели. Проверки приостановлены на время перезапуска. Дождитесь подтверждения версии.';
    drawPanelRelease();
    const until=Date.now()+300000;
    let seenBusy=false, failures=0;
    while (Date.now()<until) {
      await new Promise(resolve=>setTimeout(resolve,restartDelay(failures)));
      let status;
      try { status=await api('release-status'); failures=0; } catch { failures++; continue; }
      if (status.busy) { seenBusy=true; continue; }
      panelRelease=status;
      if (status.version===target && (target!==r.version || status.preview===false)) {
        versionList=null; selectedVersion='';
        panelResult=`Установлена версия ${status.version}. Перезагрузите страницу для нового интерфейса.`;
        showToast(panelResult);
        return;
      }
      if (status.result?.at!==r.result?.at && lastOutcome(status)) { panelResult=lastOutcome(status); return; }
      if (seenBusy || (!switching && (status.error || status.latest!==r.latest))) break;
    }
    panelResult='Установка не подтверждена. Проверьте версию и журнал /tmp/keenetic-monitor-release.log.';
  } catch (error) { panelResult=error.message; }
  finally { panelInstalling=false; drawPanelRelease(); }
}
let nextQuick = 0, nextZ2r = 0, configInfo = null, zMessage = '', noteText = '', activeNote = '';
const quickIds = ['youtube','chatgpt','telegram','whatsapp'];
function quickSites() {
  const tiles = accessServices.filter(([id])=>quickIds.includes(id)).map(([id,name])=>{
    const r = accessTests.sites.get(id);
    const line=(name,value)=>`<span class="${value?.status==='ok'?'ok':value?'warn':''}"><span>${name}</span><strong>${esc(value?.status==='ok'?probeMs(value.delayMs??value.totalMs):serviceResultText(value))}</strong></span>`;
    const checkedAt=Math.max(r?.checkedAt||0,accessTests.comparisons.get(id)?.checkedAt||0);
    const stale=checkedAt&&(Date.now()/1000-checkedAt>21600||checkedAt>Date.now()/1000+120);
    return `<div class="site-tile${stale?' tile-stale':''}"><b>${esc(name.replace(' Web',''))}</b>${directEnabled(id)?line('Напрямую',accessTests.comparisons.get(id)):''}${!proxyEnabled(id,r)?'':line('Mihomo',r)}<small>${accessTests.current===id?'Проверяю…':(stale?'Устарело · ':'')+checkedTime(checkedAt)}</small></div>`;
  }).join('');
  return `<section class="site-block"><div class="section-head"><h2>Доступность сайтов</h2><div class="site-tools"><button class="mini-button" data-sites-edit>Настроить сайты</button><button class="mini-button" data-quick ${accessTests.running||!tiles?'disabled':''}>${accessTests.running==='quick'?'Проверяю…':'Проверить сайты'}</button></div></div><div class="quick-sites">${tiles||'<span>Выберите сайты для обзора в настройках.</span>'}</div></section>`;
}
function configLine() {
  const c=configInfo;
  return versionLine('Конфиг',c?.installed?.slice(0,10),c?.latest?.slice(0,10),c?.available);
}
function refreshMaintenance() {
  if (['overview','packages','apps'].includes(state.view)) render();
}
async function loadZ2r() {
  nextZ2r=Date.now()+300000;
  try { configInfo=await api('z2r-status'); }
  catch { configInfo=null; }
  refreshMaintenance();
}
function maintenanceStrip() {
  if (state.data?.integrations && !detected("zator")) return "";
  const z=state.data.zatorUpdate || {}, c=configInfo;
  const btn=(op,name)=>`<button class="mini-button" data-zoperation="${op}" ${state.busy?'disabled':''}>${name}</button>`;
  const install = z.checkedAt && !z.error && state.data.now-z.checkedAt<86400;
  const releases=[['zapret2','nfqws2'],['zator','Zator / WebUI'],['xkeen-ui','XKeen UI'],['mihomo','Mihomo'],['xkeen','XKeen']];
  return `<details class="data-disclosure" data-disclosure-key="z2-maint" ${state.disclosures['z2-maint']?'open':''}><summary>Обслуживание Z2R · ${c?.available?'Есть новый конфиг':'Резервные копии'} · Описания релизов</summary>
    <div class="disclosure-body z-maint">
      <b>Конфиг Zapret2</b><p>Рабочий · ${esc(c?.installed || 'нет данных')}<br>Шаблон · ${esc(c?.latest || 'нет данных')}</p>
      <div class="update-actions">${btn('refresh','Сверить конфиг')}${btn('backup','Создать копию')}${c?.available ? btn('preview','Проверить перенос')+btn('config','Применить с копией'):''}
      ${install && z.available ? btn('core','Обновить Zator до '+esc(z.latest)):''}${install && z.webAvailable && !z.available ? btn('webui','Обновить WebUI до '+esc(z.latest)):''}</div>
      <p>Последняя копия · ${esc(c?.backup || 'не найдена')}<br>Восстановление настроек доступно в Z2R. Переустановка nfqws2 выполняется отдельно через штатное меню Z2R.</p>
      ${zMessage?`<p role="status">${esc(zMessage)}</p>`:''}
      <b>Описания релизов</b><div class="update-actions">${releases.map(([id,label])=>`<button class="mini-button" data-notes="${id}">${label}</button>`).join('')}</div>
      ${noteText?`<pre>${esc(noteText)}</pre>`:''}
    </div></details>`;
}
async function getNotes(id) {
  activeNote=id; noteText='Загрузка…'; refreshMaintenance();
  try {
    const n=await api('release-notes',null,'&component='+encodeURIComponent(id));
    if (activeNote===id) noteText=n.key+'\n\n'+(n.body || 'Автор не опубликовал описание.');
  } catch(e) { if (activeNote===id) noteText=e.message; }
  refreshMaintenance();
}
async function maintainZ2r(operation) {
  if (state.busy) return;
  if (operation==='refresh') return loadZ2r();
  const program=['core','webui'].includes(operation);
  const expected=program?state.data.zatorUpdate.latest:configInfo?.latest;
  if (operation==='config' && !confirm(`Применить шаблон ${expected} с резервной копией и переносом настроек? Нестандартные ручные правки могут потеряться. Zapret2 кратковременно перезапустится.`)) return;
  if (program && !confirm(`Установить ${operation==='core'?'Zator вместе с WebUI':'WebUI'} ${expected}? Будут сохранены копии программы и настроек. При ошибке восстановление программы может потребовать SSH. Живой конфиг применяется отдельно.`)) return;
  state.busy=true; zMessage='Выполняется операция Z2R…'; refreshMaintenance();
  try {
    const result=await api('z2r-maintenance',{operation,expected});
    zMessage=result.output;
    if (program) { try { await api('zator-check',null,'&refresh=1'); } catch { zMessage+=' Повторите сверку релиза.'; } }
    await fetchSnapshot(true);
  } catch(e) { zMessage=e.message; showToast(zMessage,true); }
  finally { state.busy=false; await loadZ2r(); }
}
function zatorUpdateMarkup() {
  if (!detected("zator")) return "";
  const z = state.data?.zatorUpdate || {};
  const pending = !z.checkedAt || z.checkRequired || Boolean(z.error);
  const changed = Boolean(z.available || z.webAvailable);
  const summary = z.checkedAt ? `${esc(z.installed || '—')} · WebUI ${esc(z.webInstalled || '—')}` : `Установлено ${esc(z.installed || '—')} · WebUI ${esc(z.webInstalled || '—')}`;
  const latest = z.error ? `Проверка не удалась · ${esc(z.error)}` : z.latest ? `Последний ${esc(z.latest)}${z.latestDate ? ` · ${esc(z.latestDate)}` : ''}` : 'Проверка релиза ещё не выполнялась';
  const availability = changed ? `Доступно обновление${z.available && z.webAvailable ? ' Zator и WebUI' : z.available ? ' Zator' : ' WebUI'}` : pending ? 'Проверить' : 'Актуален';
  return `<section class="panel zator-update"><div class="panel-title"><div><h2>Zator · Z2R</h2><p>Сверка локальных SHA для ядра и WebUI · канал ${esc(z.channel || 'stable')}</p></div><span class="status-pill ${changed || pending ? 'warn' : ''}">${availability}</span></div><div class="zator-state"><b>${summary}</b><span>${latest}</span>${z.checkedAt ? `<small>Проверено ${fmtAge(Math.max(0, Math.floor(Date.now() / 1000) - z.checkedAt))}</small>` : ''}</div><div class="update-actions"><button class="secondary-button" data-zator-check ${state.busy ? 'disabled' : ''}>${state.busy ? 'Проверяю…' : 'Проверить Zator'}</button></div><p class="update-hint">Установка и резервное копирование доступны в блоке «Обслуживание Z2R».</p></section>`;
}
function packagesView(data) {
  const status = data.opkg, refresh = data.opkgRefresh, x = data.xkeenUpdate || {};
  const installedCount = data.packages.filter((item) => state.packageCategory === 'all' || packageCategory(item.name) === state.packageCategory).length;
  return `<section class="panel"><div class="panel-title"><div><h2>Обновления</h2><p>Обновление списка и обновление установленного пакета — разные действия.</p></div><span class="count-chip">${status.label}</span></div>
    ${refresh ? `<p class="update-hint">Обновление списков из панели · ${checkedTime(refresh.at)} · ${refresh.ok ? 'успешно' : 'ошибка'}${!refresh.ok && refresh.lastSuccess ? ` · Последнее успешное ${checkedTime(refresh.lastSuccess)}` : ''}</p>` : ''}
    <div class="update-actions package-actions"><button class="primary-button" data-refresh-opkg ${state.refreshing ? 'disabled' : ''}>${state.refreshing ? 'Обновляю каталог…' : 'Обновить списки и каталог Entware'}</button>${detected('xkeen')?`<button class="secondary-button" data-xkeen-check ${state.busy ? 'disabled' : ''}>${state.busy ? 'Проверяю…' : 'Проверить XKeen'}</button>${x.available ? `<button class="primary-button" data-xkeen-update ${state.busy ? 'disabled' : ''}>Обновить XKeen · ${esc(x.latest)}</button>` : ''}`:''}</div>
    ${detected('xkeen')?`<p class="update-hint">XKeen: установлена ${esc(x.installed || '—')}, последняя ${esc(x.latest || 'не проверена')}${x.checkedAt ? ` · проверено ${fmtAge(Math.max(0, Math.floor(Date.now() / 1000) - x.checkedAt))}` : ''}${x.error ? ` · ${esc(x.error)}` : ''}. Обновление XKeen запускает штатный updater только после повторной проверки версии.</p>`:''}
    <p class="update-hint">${status.summary}</p>
    </section>
    ${zatorUpdateMarkup()}
    ${maintenanceStrip()}
    ${catalogSection()}
    <div class="section-head"><div><h2>Все установленные пакеты</h2><p>Список из базы opkg на разделе /opt.</p></div><span class="count-chip">${data.packages.length} пакетов</span></div>
    <div class="toolbar"><label class="search-box"><span>⌕</span><input id="packageSearch" type="search" placeholder="Поиск по названию…" value="${esc(state.search)}"></label><select class="select-control" id="packageCategory">${['all', 'Прокси и фильтрация', 'Системные компоненты', 'Библиотеки и база', 'Утилиты'].map((category) => `<option value="${category}" ${state.packageCategory === category ? 'selected' : ''}>${category === 'all' ? 'Все категории' : category}</option>`).join('')}</select></div>
    <details class="data-disclosure" data-disclosure-key="packages" ${state.disclosures.packages ? 'open' : ''}><summary><span id="packageDisclosureLabel">Показать пакеты · ${installedCount}</span><span class="disclosure-action">Развернуть</span></summary><div class="disclosure-body"><div class="table-wrap"><table class="data-table"><thead><tr><th>Пакет</th><th>Категория</th><th>Установлен</th><th>Доступен</th><th>Действие</th></tr></thead><tbody id="packageRows">${packageRows(data.packages, data.upgrades, state.search, state.packageCategory)}</tbody></table></div></div></details>
    <div class="section-head"><div><h2>Источники и индексы</h2><p>Настроенные Entware/Keenetic feeds и community feeds</p></div></div>
    <div class="table-wrap index-table"><table class="data-table"><thead><tr><th>Источник</th><th>Возраст списка</th><th>Состояние</th></tr></thead><tbody>${status.sources.map(s => `<tr><td><b>${esc(s.name)}</b>${s.community ? '<span class="feed-tag">community</span>' : ''}<small>${esc(s.url)}</small></td><td>${s.index ? fmtAge(s.index.ageSeconds) : '—'}</td><td><span class="status-pill ${s.label === 'Свежий' ? '' : 'warn'}">${s.label}</span></td></tr>`).join('')}</tbody></table></div>`;
}
function logLevelName(level) { return ({ C: 'Критично', E: 'Ошибка', W: 'Внимание', N: 'Уведомление', I: 'Информация' })[level] || level; }
function levelClass(level) { return level === 'C' || level === 'E' ? 'error' : level === 'W' ? 'warning' : 'info'; }
let diagnosticReport=null, diagnosticBusy=false, logAge='all';
const ageNames={recent:'За сутки',resolved:'Устранено',planned:'Перезапуск',old:'История',unknown:'Без даты'};
function classifyEntry(item,data){
  if(!data||typeof eventTime!=='function')return 'unknown';
  const at=eventTime(item,data);
  if(at==null)return 'unknown';
  const result=typeof panelRelease!=='undefined'&&panelRelease?.result;
  if(item.source==='Nginx' && /connect\(\) failed .*connection refused.*upstream: "http:\/\/127\.0\.0\.1:4173\/cgi-bin\/api\.sh\?action=release-status\b/i.test(item.message)
    && result?.state==='installed' && result.stage==='complete' && at<=result.at && result.at-at<=30)return 'planned';
  const match=/network conflict: hosts ([\da-f:]+) and ([\da-f:]+) have the same IPv4 address ([\d.]+)\./i.exec(item.message);
  if(match && state.networkInfo?.readAt>=at && data.now-state.networkInfo.readAt<=300){
    const bridge=/\"Bridge(\d+)\"/i.exec(item.message)?.[1];
    const addresses=match.slice(1,3).map(mac=>state.networkInfo.clients?.find(c=>c.interface==='br'+bridge && c.mac.toLowerCase()===mac.toLowerCase())?.ip);
    if(addresses.every(Boolean)&&addresses[0]!==addresses[1]&&addresses.includes(match[3]))return 'resolved';
  }
  return data.now-at>86400?'old':'recent';
}
function diagnosticPanel(data){
  const counts={};
  for(const entry of data.logs){
    if(!['C','E','W'].includes(entry.level))continue;
    const age=classifyEntry(entry,data);
    counts[age]=(counts[age]||0)+1;
  }
  const both=['127.0.0.1',data.lanIp].every(ip=>ip&&data.listeners?.some(x=>x.protocol==='TCP' && x.port===4173 && x.address===ip && x.process==='uhttpd'));
  const r=diagnosticReport;
  const configNotes=[];
  if(r?.config){
    if(r.remote && (!r.config.domain||!r.config.port))configNotes.push('В настройках панели сохранён домен, но в конфигурации роутера не найдены домен или порт 4173. Проверьте правило HTTPS и имя хоста в настройках владельца.');
    for(const [id,name] of [['vpn','OpenConnect'],['ntce','Анализ трафика']]){
      if(!r.config[id])configNotes.push(name+' · команда включения не обнаружена. Если служба не нужна, исключите её из наблюдения в разделе «Службы».');
    }
  }
  const lines=r?.error?'Не удалось выполнить проверку. Проверьте подключение и версию панели.':r?
    [r.files==='ok'?'13 файлов совпадают с выпуском':r.files==='changed'?'Файлы отличаются. Проверьте изменения и восстановите доверенную копию.':'Контрольные суммы недоступны',
      r.listeners?'Оба адреса слушает процесс панели':'Проверьте службу панели и адрес LAN',
      r.missing.length?'Нет команд · '+r.missing.join(', '):'Зависимости найдены',
      'API отвечает · '+new Date(r.at*1000).toLocaleString('ru-RU')].join(' · '):'';
  return `<section class="panel event-overview kc-diagnostics"><div class="panel-title"><h2>Центр диагностики</h2>
    <button class="secondary-button" data-panel-diagnose ${diagnosticBusy?'disabled':''}>${diagnosticBusy?'Проверяю…':'Проверить панель'}</button></div>
    <p>${both?'Панель слушает LAN и 127.0.0.1:4173.':'Не удалось подтвердить оба адреса панели на порту 4173.'} Для KeenDNS / CrazeDNS проверяется локальный адрес. Доступ извне не тестируется.</p>
    <output role="status">${esc(lines)}</output>${configNotes.map(note=>`<p>${esc(note)}</p>`).join('')}
    <div class="event-topics">${Object.entries({all:'Все записи',...ageNames}).map(([k,label])=>`<button class="mini-button" data-age="${k}" aria-pressed="${logAge===k}">${label}${k==='all'?'':' · '+(counts[k]||0)}</button>`).join('')}</div>
    <p>Счётчики ошибок и предупреждений до фильтрации. «Устранено» означает разные адреса в свежей таблице ARP. Откройте «Сеть» для её обновления. Причины и рекомендации доступны в разборе событий.</p></section>`;
}
const logTopics=[
  ['ip','Конфликты IP',/network conflict/i,'Сверьте оба MAC и аренды DHCP. Если адреса уже разные, проверьте, повторяется ли конфликт при переподключении.'],
  ['proxy','KeenDNS / CrazeDNS и nginx',/connect\(\) failed|upstream timed out|connection reset by peer.*upstream/i,'При повторных отказах проверьте оба адреса панели, порт назначения и состояние процесса.'],
  ['scan','Подозрительные запросы',/malicious request:/i,'Проверьте доступ к управлению и правила KeenDNS / CrazeDNS. Запрос сам по себе не подтверждает взлом.'],
  ['auth','Ошибки входа',/failed (?:password|login|publickey)|(?:password|login|authentication|auth) (?:failed|failure|attempt failed)|bad password|invalid user/i,'Сверьте время с собственными попытками входа. Учитывайте сохранённые пароли приложений.'],
  ['rci','Доступ к RCI',/obsolete unauthenticated loopback RCI access/i,'Проверьте локальные приложения, которые обращаются к RCI без токена.'],
  ['dns','Ошибки DoH',/https-dns-proxy.*?response code:\s*(400|413)\b/i,'Проверьте адрес DoH и ответы резолвера. Ошибки HTTP 400 и 413 относятся к отдельным запросам.']
];
function logIndex(logs) {
  const sources=new Map(), topics=new Map(logTopics.map(([key])=>[key,[]]));
  for(const item of logs){
    const source=item.source||'KeeneticOS';
    sources.set(source,(sources.get(source)||0)+1);
    const match=logTopics.find(([, ,pattern])=>pattern.test(item.message));
    if(match)topics.get(match[0]).push(item);
  }
  return {sources,topics};
}
function eventOverview(index,ports) {
  const current=logTopics.find(([key])=>key===state.logTopic);
  const buttons=[['all','Все записи'],...logTopics].map(([key,title])=>{
    const count=index.topics.get(key)?.length;
    return `<button type="button" class="mini-button" data-topic="${key}" aria-pressed="${key===state.logTopic}" ${count===0 && key!==state.logTopic?'disabled':''}>${title}${count==null?'':` <b>${count}</b>`}</button>`;
  }).join('');
  return `<section class="panel event-overview"><div class="panel-title"><h2>Безопасность и DNS</h2>
    <button class="text-link" data-navigate="ports">${ports.warnings.length?'Рост портов · '+ports.warnings.length:'Проверить порты'} ↗</button></div>
    <div class="event-topics">${buttons}</div>
    <p>${current?current[3]:'Сводка по видимым записям снимка до поиска и фильтрации. Выберите категорию для просмотра строк.'}</p></section>`;
}
function filterLogs(logs,query='',level='all',source='all'){
  const term=query.trim().toLowerCase();
  return logs.filter(item=>(level==='all'||item.level===level) &&
    (source==='all'||(item.source||'KeeneticOS')===source) &&
    (!term||`${item.source||'KeeneticOS'} ${item.message} ${item.time} ${logLevelName(item.level)}`.toLowerCase().includes(term)));
}
function selectedLogs(logs,index){
  const pool=state.logTopic==='all'?logs:index.topics.get(state.logTopic);
  const rows=logAge==='all'?pool:pool.filter(item=>['C','E','W'].includes(item.level)&&classifyEntry(item,state.data)===logAge);
  return filterLogs(rows,state.search,state.logLevel,state.logSource);
}
const eventRules=[
  [/connection reset by peer.*upstream/i,'Сброс соединения приложением','Сверьте upstream в журнале nginx и время перезапуска целевой службы. Запрос мог относиться к другому веб-интерфейсу.','ports'],
  [/extra_service_json: not found/i,'Ошибка модуля обнаружения','Запустите проверку файлов панели. Если ошибка повторяется, восстановите проверенную копию.','maintenance'],
  [/Нет ответа Telegram API|TLS handshake timeout/i,'Тайм-аут внешнего сервиса','Сравните прямой доступ и прокси, проверьте DNS и системное время.','network'],
  [/received SIGTERM/i,'Остановка процесса','Проверьте состояние службы и время обновления. Сигнал остановки сам по себе не означает аварию.','apps'],
  [/connect\(\) failed .*connection refused.*upstream/i,'Отказ подключения к приложению','Проверьте, работало ли приложение в момент запроса и совпадают ли его адрес и порт с настройками Nginx.','ports'],
  [/upstream timed out/i,'Тайм-аут ответа приложения','Проверьте время ответа приложения и загрузку в этот период.','history'],
  [/out of memory|oom-kill|killed process/i,'Нехватка памяти','Сопоставьте время с расходом памяти и перезапусками служб.','history'],
  [/high memory pressure/i,'Нагрузка на память','Посмотрите пиковое потребление памяти и список процессов.','history'],
  [/network conflict/i,'Конфликт адресов','Сверьте адреса клиентов и закреплённые аренды DHCP.','network'],
  [/NDM feedback failed|Dhcp::Pool:.*system failed/i,'Ошибка DHCP','Проверьте пул адресов, аренды и состояние службы DHCP.','apps'],
  [/Dns::Route::EventSink:.*system failed/i,'Ошибка маршрута DNS','Сравните результаты проверки DNS и маршрут до сервера.','network'],
  [/no space left on device/i,'Недостаточно места','Проверьте свободное место и размер журналов на накопителе.','maintenance'],
  [/read-only file system/i,'Запись на диск недоступна','Проверьте состояние накопителя и сообщения ядра о вводе-выводе.','maintenance'],
  [/address already in use/i,'Адрес занят','Сверьте адрес, протокол и программу, которая уже слушает порт.','ports']
];
function eventRule(message){
  const doh=message.match(/https-dns-proxy.*?response code:\s*(400|413)\b/i);
  if(doh)return ['DoH · HTTP '+doh[1],(doh[1]==='413'?'Запрос отклонён из-за размера. ':'Сервер отклонил запрос. ')+'Сверьте URL DoH и проверьте каждый сервер отдельно.','network'];
  for(const [,title,test,help] of logTopics)if(test.test(message))return [title,help];
  for(const [test,title,help,target] of eventRules)if(test.test(message))return [title,help,target];
}
function eventClock(epoch,data){
  const zone=/ ([+-])(\d{2}):?(\d{2})$/.exec(data.time||'');
  const offset=zone?(+zone[2]*60 + +zone[3])*(zone[1]==='-'?-1:1):-new Date(epoch*1000).getTimezoneOffset();
  const stamp=new Date((epoch+offset*60)*1000).toISOString();
  return stamp.slice(0,10).split('-').reverse().join('.')+' '+stamp.slice(11,19);
}
function eventAnalysis(rows,data){
  const groups=new Map(),timeline=[];
  let unknown=0;
  for(const item of rows){
    const time=eventTime(item,data);
    const source=item.source||'KeeneticOS';
    const entry={time,item,source};
    if(time==null)unknown++;else timeline.push(entry);
    const message=String(item.message||'');
    const age=classifyEntry(item,data);
    const rule=age==='planned'?['Перезапуск панели при обновлении','Запрос статуса совпал с завершившейся установкой. При повторении вне обновления проверьте порт 4173.','maintenance']:
      age==='resolved'?['Устройства получили разные адреса','По последнему снимку ARP конфликт устранён. Проверьте повторяемость при следующем подключении.','network']:eventRule(message);
    if(!rule&&!['C','E','W'].includes(item.level))continue;
    const normalized=rule?'':message.replace(/^(?:\[\s*\d+(?:\.\d+)?\]|(?:time=")?\d{4}[-/]\d\d[-/]\d\d[T ]\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:?\d\d)?"?)\s+/,'').trim();
    const key=JSON.stringify([source,rule?.[0]||null,normalized]);
    if(!groups.has(key))groups.set(key,{key,source,rule,title:rule?.[0]||normalized.slice(0,100)||'Без текста',entries:[],latest:null,first:null});
    const group=groups.get(key);
    group.entries.push(entry);
    if(time!=null){
      if(group.latest==null||time>group.latest)group.latest=time;
      if(group.first==null||time<group.first)group.first=time;
    }
  }
  const issues=[...groups.values()].filter(g=>g.rule||g.entries.length>1)
    .sort((a,b)=>b.entries.length-a.entries.length||(b.latest??-1)-(a.latest??-1));
  timeline.sort((a,b)=>a.time-b.time);
  return {issues,timeline,unknown};
}
function eventContext(group,timeline,seconds=120){
  if(group.latest==null)return [];
  return timeline.filter(x=>x.source!==group.source&&Math.abs(x.time-group.latest)<=seconds)
    .sort((a,b)=>Math.abs(a.time-group.latest)-Math.abs(b.time-group.latest)).slice(0,8).sort((a,b)=>a.time-b.time);
}
let logMode='rows',activeAnalysis=null,contextSeconds=120;
const contextWindows=new Map([[30,'30 секунд'],[120,'2 минуты'],[300,'5 минут']]);
function issueDetail(index){
  const group=activeAnalysis?.issues[index];
  if(!group)return '';
  const [,help,target]=group.rule||[];
  const context=eventContext(group,activeAnalysis.timeline,contextSeconds);
  const line=({item,source,time},relative)=>{
    const seconds=Math.round(time-group.latest);
    return `<div class="event-line"><small>${relative?(seconds>0?'+':'')+seconds+' с · ':''}${esc(source)} · ${time==null?esc(item.time||'—'):eventClock(time,state.data)} · ${esc(logLevelName(item.level))}</small><div>${esc(item.message)}</div></div>`;
  };
  const ordered=group.entries.slice().sort((a,b)=>(b.time??-1)-(a.time??-1));
  return `${help?`<p>${esc(help)}</p>`:''}${target?`<button class="text-link" data-navigate="${target}">${views[target]?.[0]||'Перейти к проверке'} →</button>`:''}
    ${group.latest==null?'<p>Нет точного времени для сопоставления.</p>':context.length?`<h4>Другие источники · ±${contextWindows.get(contextSeconds)} от последнего события</h4>
    <p>До 8 ближайших записей из текущей выборки. Совпадение по времени не доказывает общую причину.</p>
    ${context.map(e=>line(e,true)).join('')}`:'<p>Рядом по времени нет записей других источников в выборке.</p>'}
    <h4>Исходные записи · ${ordered.length}</h4>${ordered.map(e=>line(e,false)).join('')}`;
}
function analysisView(filtered){
  const opened=new Set(Array.from(document.querySelectorAll('#logRows [data-event-group][open]'),
    el=>activeAnalysis?.issues[Number(el.dataset.eventGroup)]?.key));
  activeAnalysis=eventAnalysis(filtered,state.data);
  const {issues,unknown}=activeAnalysis;
  return `<div class="analysis-summary"><div class="analysis-options"><strong>Групп · ${issues.length}</strong><label>Интервал ± <select class="select-control" id="eventWindow">${Array.from(contextWindows,([seconds,label])=>`<option value="${seconds}" ${seconds===contextSeconds?'selected':''}>${label}</option>`).join('')}</select></label></div>
    ${unknown?`<p>Без точного времени · ${unknown}. Эти записи исключены из сравнения по времени.</p>`:''}
    <p>Повторы и распознанные события в текущей выборке. Время ${state.data.time?.match(/ [+-]\d{2}:?\d{2}$/)?'роутера':'браузера'} · ДД.ММ.ГГГГ.</p></div>
    ${issues.map((g,i)=>`<details class="event-group" data-event-group="${i}" ${opened.has(g.key)?'open':''}><summary><span>${esc(g.source)} · ${esc(g.title)}</span><b>× ${g.entries.length}</b>
      ${g.latest!=null?`<small>${eventClock(g.first,state.data)}${g.latest!==g.first?' → '+eventClock(g.latest,state.data):''}</small>`:''}</summary>
      <div class="event-body"></div></details>`).join('')||'<p>Повторяющихся ошибок и распознанных событий в выборке нет.</p>'}`;
}
function logResults(filtered){
  if(logMode==='analysis')return analysisView(filtered);
  activeAnalysis=null;
  return fullLogRows(filtered);
}
function logSwitch(){
  return `<div class="log-switch">${['rows','analysis'].map((m,i)=>`<button class="mini-button" data-log-mode="${m}" aria-pressed="${m===logMode}">${i?'Разбор событий':'Журнал'}</button>`).join('')}</div>`;
}
function refreshLogRows(){
  const logs=visibleLogs();
  const filtered=selectedLogs(logs,state.logTopic==='all'?null:logIndex(logs));
  $('#logRows').innerHTML=logResults(filtered);
  $('[data-disclosure-key="logs"]').open=true;
  $('#logDisclosureLabel').textContent=`Записи · ${filtered.length}`;
}
function fullLogRows(filtered) {
  if (!filtered.length) return '<div class="empty-state"><span>⌕</span>Записи не найдены.</div>';
  const row=item=>`<div class="log-item"><span class="log-source">${esc(item.source || 'KeeneticOS')}</span><span class="log-level ${levelClass(item.level)}">${esc(logLevelName(item.level))}</span><span class="log-time">${esc(item.time)}</span><span class="log-message" title="${esc(item.message)}">${esc(item.message)}</span></div>`;
  const grouped=new Map(), rendered=[];
  for(const item of filtered){
    const type=/malicious request:/i.test(item.message)?'scan':item.message.match(/https-dns-proxy.*?response code:\s*(400|413)\b/i)?.[1];
    if(!type){rendered.push(row(item));continue;}
    const key=type+'-'+item.source+'-'+item.level;
    if(!grouped.has(key)){const group={type,items:[]};grouped.set(key,group);rendered.push(group);}
    grouped.get(key).items.push(item);
  }
  return `<div class="log-list">${rendered.map(group=>{
    if(typeof group==='string')return group;
    const {type,items}=group;
    const scan=type==='scan';
    const title=scan?'Запросы к служебным файлам':`DNS через HTTPS · HTTP ${type}`;
    const help=scan?'KeeneticOS пометила запросы как подозрительные. Проверьте доступ к управлению из интернета, пробросы портов и защиту KeenDNS / CrazeDNS. Эта запись сама по себе не подтверждает утечку.':
      (type==='413'?'Сервер отклонил запрос из-за размера. ':'Сервер отклонил некорректный запрос. ')+'Сверьте адрес DoH с настройками провайдера и проверьте каждый сервер отдельно в разделе «Сеть». В записи нет имени проблемного сервера.';
    return `<details class="log-cluster"><summary>${esc(title)} · ${items.length} <small>${esc(items[0].time)}</small></summary><p>${help}</p>${items.map(row).join('')}</details>`;
  }).join('')}</div>`;
}
let hiddenLogs = new Set(), managedLogs = [], logsBusy = false;
function logKey(item) { return JSON.stringify([item.source,item.time,item.level,item.message]); }
function visibleLogs() { return state.data.logs.filter(item => !hiddenLogs.has(logKey(item))); }
async function manageLogs(id) {
  if (logsBusy) return;
  const file = managedLogs.find(row => row.id === id);
  if (id && (!file || !confirm(`Очистить весь файл ${file.path} (${file.bytes} Б)? Фильтры не применяются. Восстановить записи нельзя.`))) return;
  logsBusy = true;
  try {
    if (file) {
      await api('logs-clear', { id, stamp: file.stamp });
      managedLogs = [];
      showToast('Файл журнала очищен.');
      await fetchSnapshot(true);
    }
    managedLogs = await api('logs-list', {});
    if (!managedLogs.length) showToast('Доступных файлов журналов нет.');
  } catch (error) { showToast(error.message, true); }
  finally { logsBusy = false; if (state.view === 'logs') render(); }
}
function logsView(data) {
  data = { ...data, logs: visibleLogs() };
  if (hiddenLogs.size && !data.logs.length) state.logSource = 'all';
  const choices = [['all', 'Все уровни'], ['C', 'Критические'], ['E', 'Ошибки'], ['W', 'Предупреждения'], ['N', 'Уведомления'], ['I', 'Информация']];
  const sourceSet = new Set(['KeeneticOS','Ядро','Nginx','Telegram Bot',...osServices.map(row=>row[3])]);
  for (const service of data.services || []) for (const source of serviceLogSources[service.id] || []) sourceSet.add(source);
  for (const item of data.logs) sourceSet.add(item.source || 'KeeneticOS');
  const sources = [...sourceSet].sort();
  const index=logIndex(data.logs);
  if(!sourceSet.has(state.logSource))state.logSource='all';
  const filtered=selectedLogs(data.logs,index);
  const sourceOptions = sources.map((source) => {
    const count=index.sources.get(source)||0;
    return `<option value="${esc(source)}" ${state.logSource === source ? 'selected' : ''}>${esc(source)} · ${count}</option>`;
  }).join('');
  return `${diagnosticPanel(data)}${eventOverview(index,data.ports)}<div class="toolbar"><label class="search-box"><span>⌕</span><input id="logSearch" type="search" placeholder="Поиск по журналу…" value="${esc(state.search)}"></label><div class="toolbar-right"><select class="select-control" id="logLevel">${choices.map(([value, label]) => `<option value="${value}" ${state.logLevel === value ? 'selected' : ''}>${label}</option>`).join('')}</select><select class="select-control" id="logSource"><option value="all">Все источники</option>${sourceOptions}</select><span class="count-chip">Всего · ${data.logs.length}</span></div></div><section class="panel log-results">${logSwitch()}<details class="data-disclosure" data-disclosure-key="logs" ${state.disclosures.logs ? 'open' : ''}><summary><span id="logDisclosureLabel">Записи · ${filtered.length}</span><span class="disclosure-action">Развернуть</span></summary><div class="disclosure-body" id="logRows">${logResults(filtered)}</div></details><details class="log-tools" data-disclosure-key="log-tools" ${state.disclosures['log-tools']?'open':''}><summary>Источники и очистка журнала</summary><p>Журналы доступа пропущены. Для служб без файла могут отображаться сообщения KeeneticOS.</p><div class="file-tools"><button class="secondary-button" data-log-hide>${hiddenLogs.size ? 'Вернуть записи' : 'Скрыть текущие записи всех источников'}</button><button class="secondary-button" data-log-list>Файлы для очистки</button></div>${managedLogs.map(row => `<div class="file-tools"><code>${esc(row.path)} · ${row.bytes} Б</code><button class="mini-button" data-log-clear="${row.id}" ${!row.bytes ? 'disabled' : ''}>Очистить файл</button></div>`).join('')}</details></section>`;
}

const accessServices = [
  ["youtube","YouTube","www.youtube.com"],
  ["chatgpt","ChatGPT","chatgpt.com"],
  ["telegram","Telegram Web","web.telegram.org"],
  ["whatsapp","WhatsApp Web","web.whatsapp.com"],
  ["github","GitHub","github.com"],
  ["yandex","Яндекс","ya.ru"],
  ["google","Google","www.google.com"],
  ["play","Google Play","play.google.com"],
  ["gosuslugi","Госуслуги","www.gosuslugi.ru"],
  ["entware","Entware","bin.entware.net"],
  ["gmail","Gmail","mail.google.com"],
  ["instagram","Instagram","www.instagram.com"],
  ["vk","VK","vk.com"],
  ["music","Яндекс Музыка","music.yandex.ru"],
  ["rutube","RuTube","rutube.ru"],
  ["steam","Steam","store.steampowered.com"],
  ["cloudflare","Cloudflare","www.cloudflare.com"],
];
const accessTests = { running: '', current: '', dnsSite:'github', sites: new Map(), comparisons: new Map(), dns: new Map() };
const probeMs = (ms) => Number.isFinite(ms) ? (ms === 0 ? '<1 мс' : `${ms} мс`) : '—';
const checkedTime = (at) => at ? new Date(at * 1000).toLocaleString('ru-RU') : '—';
function dnsResultText(r) {
  if (!r) return 'Ещё не проверено';
  if (r.error) return r.error;
  if (r.status === 'ok') return probeMs(r.ms);
  if (r.status === 'timeout') return 'Таймаут';
  if (r.status === 'id-mismatch') return 'ID ответа не совпал с запросом';
  if (r.status === 'no-response') return 'Нет ответа';
  if (r.status === 'no-address') return 'Нет IPv4-адреса';
  return r.rcode || 'Ошибка DNS';
}
const builtinSites = [...accessServices];
let siteSettings, draftSites=[];
function applySites(config) {
  siteSettings=config;
  const rows=config.sites.map(({id})=>builtinSites.find(row=>row[0]===id)||[id,id.slice(4),id.slice(4)]);
  accessServices.splice(0,accessServices.length,...rows);
  quickIds.splice(0,quickIds.length,...config.sites.filter(s=>s.quick).map(s=>s.id));
  const ids=new Set(config.sites.map(s=>s.id));
  for(const key of accessTests.sites.keys())if(!ids.has(key))accessTests.sites.delete(key);
  for(const key of accessTests.comparisons.keys())if(!ids.has(key))accessTests.comparisons.delete(key);
  const eligible=config.sites.filter(s=>s.route!=='proxy');
  if(!eligible.some(s=>s.id===accessTests.dnsSite)){
    accessTests.dnsSite=eligible[0]?.id||'';
    accessTests.dns.clear();
  }
}
const routeFor=id=>siteSettings?.sites.find(s=>s.id===id)?.route||'both';
const directEnabled=id=>routeFor(id)!=='proxy';
const proxyEnabled=(id,r)=>routeFor(id)!=='direct' && r?.status!=='absent' && (r || siteSettings?.mihomo || routeFor(id)==='proxy');
function serviceResultText(r) {
  if (r?.status==='missing') return 'Mihomo не запущен';
  if (r?.status==='private') return 'Нет публичного IPv4';
  if (r?.status==='skipped') return 'Отключено';
  if (!r) return 'Ещё не проверено';
  if (r.error) return r.error;
  if (r.status === 'absent') return 'Не установлен';
  if (r.status === 'ok') return 'Доступен';
  if (r.status === 'controller') return 'Контроллер Mihomo недоступен';
  if (r.status === 'policy') return 'В группе нет подходящего прокси';
  if (r.status === 'restricted') return `Ограничение HTTP ${r.http}`;
  if (r.status === 'probe-failed') return 'Группа не подтвердила доступ';
  if (r.status === 'dns') return `DNS · ${dnsResultText(r.dns)}`;
  return ({ http: `HTTP ${r.http}`, tls: 'Ошибка TLS', timeout: 'Таймаут', connect: 'Нет соединения', transfer: 'Ошибка передачи' })[r.status] || 'Ошибка проверки';
}
function acceptPair(p) {
  if(!p?.direct||!p.mihomo||!accessServices.some(([id])=>id===p.service))return;
  const stamp=p.checkedAt||Math.max(p.direct.checkedAt||0,p.mihomo.checkedAt||0);
  const old=accessTests.comparisons.get(p.service)?.pairAt||0;
  if(stamp<old&&old<=(state.data?.now||Date.now()/1000)+120)return;
  for(const [map,row] of [[accessTests.comparisons,p.direct],[accessTests.sites,p.mihomo]])
    map.set(p.service,{...row,checkedAt:row.checkedAt||stamp,pairAt:stamp});
}
function pairDiagnosis(d,v,now) {
  const valid=r=>r&&!['skipped','absent'].includes(r.status);
  const rows=[d,v].filter(valid);
  if(!rows.length)return 'Нет замеров';
  if(rows.some(r=>r.error))return 'Ошибка проверки';
  if(rows.some(r=>!r.checkedAt||now-r.checkedAt>21600||r.checkedAt>now+120))return 'Обновите замер';
  if(rows.length===2&&Math.abs(d.checkedAt-v.checkedAt)>120)return 'Разное время замеров';
  if(rows.every(r=>r.status==='ok'))return 'Доступно';
  if(d?.status==='dns')return 'Ошибка DNS';
  if(d?.status==='restricted'||d?.status==='http')return 'Ответ HTTP';
  if(d?.status==='tls')return 'Ошибка TLS';
  if(v?.status==='ok')return 'Только через Mihomo';
  if(d?.status==='ok')return 'Только напрямую';
  if(!valid(d))return 'Проверить Mihomo';
  if(d.status==='timeout')return d.tlsMs!=null?'Таймаут HTTPS':d.tcpMs!=null?'Таймаут после TCP':'Таймаут соединения';
  if(d.status==='connect')return 'Ошибка TCP';
  return 'Проверить доступ';
}
function dnsAdvice(r){
  if(!r?.udp||!r.tcp)return '';
  const u=r.udp.status==='ok',t=r.tcp.status==='ok';
  if(u!==t)return u?'Только UDP. Проверьте доступ по TCP.':'Только TCP. Проверьте доступ по UDP.';
  if(!u)return 'Нет записи A по обоим протоколам. Сравните с другими серверами.';
  return '';
}
function linkHealth(events,now){
  const paths=new Map();
  for(const e of events||[]){
    if(e.type!=='network'||typeof e.ok!=='boolean'||!Number.isFinite(e.time)||e.time>now+120||!e.address)continue;
    if(!paths.has(e.address))paths.set(e.address,[]);
    paths.get(e.address).push(e);
  }
  return [...paths].map(([address,rows])=>{
    rows.sort((a,b)=>b.time-a.time);
    const recent=rows.filter(row=>now-row.time<=3600);
    return {address,stale:now-rows[0].time>720,ok:rows[0].ok,time:rows[0].time,
      replies:recent.filter(r=>r.ok).length,total:recent.length};
  }).sort((a,b)=>b.time-a.time).slice(0,4);
}
function networkHealth(now){
  const vpn=availability?.states?.find(row=>row.service==='vpn');
  const stale=!vpn?.checkedAt||now-vpn.checkedAt>720||vpn.checkedAt>now+120;
  const tunnels=Object.entries(state.data?.network?.rates||{}).filter(([id])=>/^(wg|tun(?!l0$)|tap|wireguard|ovpn|vpn|ipsec|vti|sstp|l2tp)/i.test(id));
  const links=linkHealth(availability?.events,now);
  const vpnText=!vpn?'Нет проверки':stale?'Данные устарели':vpn.status==='up'?'Локальная проверка пройдена':vpn.status==='paused'?'Пауза':vpn.incident?'Сбой':'Перепроверка';
  return `<div class="beta-links"><div><b>Связь · ICMP</b>${links.map(l=>`<p>${esc(l.address)} · ${l.stale?'Устарело':l.ok?'Есть ответ':'Нет ответа'} · ${l.replies}/${l.total} за час</p>`).join('')||'<p>Нет замеров. Проверка связи настраивается в службах.</p>'}
    <small>Ответы на ping не гарантируют доступ к сайтам.</small></div>
    <div><b>VPN</b><p>${vpnText}${vpn?.detail&&!stale?` · ${esc(vpn.detail)}`:''}${vpn?.checkedAt?' · '+esc(checkedTime(vpn.checkedAt)):''}</p>
    <small>Проверка сервера не подтверждает вход клиента.</small>
    ${tunnels.length?`<details><summary>Возможные туннели · ${tunnels.length}</summary>${tunnels.map(([id,r])=>`<p>${esc(id)} · ↓ ${fmtBytes(r.rxBps)} ↑ ${fmtBytes(r.txBps)}</p>`).join('')}<small>Определены по имени интерфейса. Для проверки конкретного маршрута укажите IP назначения.</small></details>`:''}</div></div>`;
}
function deviceId(c){return c.interface+'|'+c.mac.toLowerCase();}
function deviceStorageKey(){return 'kc-devices-v1:'+JSON.stringify([state.data.model,state.data.lanIp]);}
function deviceRows(clients,known){
  const rows=new Map();
  for(const c of clients){
    const id=deviceId(c);
    if(!rows.has(id))rows.set(id,{...c,id,ips:new Set()});
    rows.get(id).ips.add(c.ip);
  }
  return [...rows.values()].map(row=>({...row,ips:[...row.ips].sort(),fresh:!!known&&!known.has(row.id)}))
    .sort((a,b)=>Number(b.fresh)-Number(a.fresh)||a.interface.localeCompare(b.interface)||a.ip.localeCompare(b.ip,undefined,{numeric:true}));
}
let deviceQuery='';
function deviceList(clients){
  let known=null;
  try{
    const saved=JSON.parse(localStorage.getItem(deviceStorageKey()));
    if(Array.isArray(saved)&&saved.length<=1024)known=new Set(saved);
  }catch{}
  const rows=deviceRows(clients,known);
  let names={};
  try{const labels=JSON.parse(localStorage.getItem(deviceStorageKey()+':labels'));if(labels&&typeof labels==='object')names=labels;}catch{}
  for(const row of rows)row.label=typeof names[row.id]==='string'?names[row.id]:'';
  return `<details class="data-disclosure" data-disclosure-key="network-clients" ${state.disclosures['network-clients']?'open':''}>
    <summary>Устройства · ${rows.length}${known?' · новых '+rows.filter(r=>r.fresh).length:''}</summary>
    <div class="disclosure-body"><div class="beta-actions">
    <input type="search" class="select-control" aria-label="Найти устройство" id="deviceQuery" value="${esc(deviceQuery)}" placeholder="Имя, IPv4, MAC или мост">
    <button class="mini-button" data-device-store="save" ${!rows.length||rows.length>1024?'disabled':''}>${known?'Заменить список':'Запомнить устройства'}</button>
    ${known?'<button class="mini-button" data-device-store="clear">Забыть список</button>':''}</div>
    <p class="port-note">Сравнение по MAC и мосту в этом браузере. Случайный MAC может выглядеть как новое устройство.</p>
    <div class="device-list">${rows.map(r=>`<div data-device-row ${deviceMatch(r.label+' '+r.ips.join(' ')+' '+r.mac+' '+r.interface)?'':'hidden'}><button type="button" class="text-link" data-device-name="${esc(r.id)}">${esc(r.label||'Назвать устройство')} ✎</button><br><b>${esc(r.ips.join(', '))}</b> <span>${esc(r.mac)} · ${esc(r.interface)}</span>${r.fresh?'<strong>Новое</strong>':''}</div>`).join('')||'Записи ARP не найдены.'}</div></div></details>`;
}
function deviceMatch(text){return text.toLowerCase().includes(deviceQuery.trim().toLowerCase());}
function diagnosisSummary(dns){
  const groups=new Map(),now=Date.now()/1000;
  for(const [id,name] of accessServices){
    const v=accessTests.sites.get(id);
    const reason=pairDiagnosis(directEnabled(id)?accessTests.comparisons.get(id):null,proxyEnabled(id,v)?v:null,now);
    if(!groups.has(reason))groups.set(reason,[]);
    groups.get(reason).push(name);
  }
  const lines=[];
  const defaults=(state.networkInfo?.routes||[]).filter(r=>/^default\s/.test(r));
  const paths=defaults.map(r=>r.match(/\bdev\s+(\S+)/)?.[1]).filter(Boolean);
  if(groups.has('Ошибка DNS'))lines.push('Проверьте резолвер кнопкой «Измерить DNS». Сбой отдельного домена ещё не означает отказ всех DNS.');
  if(groups.has('Ответ HTTP'))lines.push('Веб-сервер ответил. Проверьте код HTTP в карточке сайта и ограничения на запросы HEAD.');
  if(groups.has('Ошибка TLS'))lines.push('Сверьте время роутера и сертификаты. Соединение прервалось на этапе TLS.');
  if(groups.has('Только через Mihomo')||groups.has('Только напрямую'))lines.push('Пути дали разные результаты. Сравните правило Mihomo и маршрут к IP сайта.');
  const measured=(dns?.servers||[]).map(s=>accessTests.dns.get(`${s.address}#${s.port}`)).filter(r=>r?.udp&&r.tcp);
  const fresh=measured.filter(r=>r.checkedAt&&now-r.checkedAt<=3600&&r.checkedAt<=now+120);
  const full=fresh.filter(r=>!dnsAdvice(r)).length;
  const best=fresh.filter(r=>!dnsAdvice(r)&&Number.isFinite(r.udp.ms)&&Number.isFinite(r.tcp.ms)).sort((a,b)=>a.udp.ms+a.tcp.ms-b.udp.ms-b.tcp.ms)[0];
  const winner=best&&dns.servers.find(s=>accessTests.dns.get(`${s.address}#${s.port}`)===best);
  if(winner)lines.push(`Самый быстрый в текущем замере · ${winner.address} · UDP ${probeMs(best.udp.ms)} · TCP ${probeMs(best.tcp.ms)}. Сравнение по сумме задержек для одного домена.`);
  if(measured.length>fresh.length)lines.push('Часть замеров DNS старше часа или без времени. Повторите измерение.');
  const doh=(state.data?.logs||[]).filter(l=>/https-dns-proxy.*curl response code:\s*(400|413)\b/i.test(l.message)).length;
  if(doh)lines.push(`В журнале ${doh} ответов DoH с HTTP 400 или 413. Проверьте адрес DoH и время ошибок. Это не результат текущего замера.`);
  const metric=(title,val,note)=>`<div><small>${title}</small><strong>${esc(val)}</strong><small>${esc(note)}</small></div>`;
  const counts=Array.from(groups,([key,names])=>key==='Доступно'?'':`<li><b>${esc(key)} · ${names.length}</b> ${esc(names.slice(0,4).join(', '))}${names.length>4?' …':''}</li>`).join('');
  return `<section class="panel diagnosis"><div class="panel-title"><h2>Диагностика сети</h2><button class="mini-button" data-path-jump>Маршрут к IP ↓</button></div>
    <div class="diag-grid">${metric('Сайты',(groups.get('Доступно')?.length||0)+' / '+accessServices.length,'Успех на всех проверенных путях за 6 ч')}
    ${metric('DNS · UDP и TCP',fresh.length?full+' / '+fresh.length:'Нет замеров','Ответ A по обоим протоколам за час')}
    ${metric('Выход IPv4',paths.join(', ')||'Не определён','Основная таблица · default')}</div>
    ${networkHealth(now)}${counts?`<ul>${counts}</ul>`:''}${lines.map(line=>`<p class="port-note">${esc(line)}</p>`).join('')}</section>`;
}
function directProbeDetails(r) {
  return r && !r.error ? `<dl class="probe-details">
      <div><dt>DNS-ответ</dt><dd>${esc(probeMs(r.dns?.ms))}</dd></div><div><dt>Ответивший DNS</dt><dd>${esc(r.dns?.server || 'Не определён')}</dd></div>
      <div><dt>IP назначения</dt><dd>${esc(r.ip || r.dns?.ip || '—')}</dd></div><div><dt>TCP</dt><dd>${esc(probeMs(r.tcpMs))}</dd></div>
      <div><dt>TLS</dt><dd>${esc(probeMs(r.tlsMs))}</dd></div><div><dt>До первого байта</dt><dd>${esc(probeMs(r.firstByteMs))}</dd></div>
      <div><dt>HTTP</dt><dd>${esc(r.http || '—')}</dd></div></dl>` : '';
}
function accessDiagnostics() {
  const dns = state.networkInfo?.dns;
  const disabled = accessTests.running ? 'disabled' : '';
  const sites = accessServices.map(([id, name, host]) => {
    const via=accessTests.sites.get(id), direct=accessTests.comparisons.get(id);
    const key=`access-${id}`;
    const label=(title,r)=>`<span class="${r?.status==='ok'?'ok':r?'warn':''}">${title} · ${esc(r?.status==='ok'?probeMs(r.totalMs??r.delayMs):serviceResultText(r))}</span>`;
    return `<details class="data-disclosure" data-disclosure-key="${key}" ${state.disclosures[key]?'open':''}><summary><span class="route-comparison"><b>${esc(name)}${accessTests.current===id?' …':''}</b>${directEnabled(id)?label('Напрямую',direct):''}${!proxyEnabled(id,via)?'':label('Mihomo',via)}</span></summary>
      <div class="disclosure-body"><p>${esc(host)} · ${checkedTime(direct?.checkedAt||via?.checkedAt)}</p>
      ${directEnabled(id)?`<p>Напрямую · ${esc(serviceResultText(direct))}</p>${directProbeDetails(direct)}`:""}
      ${!proxyEnabled(id,via)?"":`<p>Mihomo · ${esc(via?.policy||'автовыбор')} · ${esc(serviceResultText(via))}. Контроллер не сообщает DNS и HTTP-код.</p>`}
      ${directEnabled(id)&&/^\d{1,3}(\.\d{1,3}){3}$/.test(direct?.ip||direct?.dns?.ip||'')?`<button class="mini-button" data-path-jump="${esc(direct.ip||direct.dns.ip)}">Подставить IP для проверки</button>`:''}
      <button class="mini-button" data-probe-site="${esc(id)}" ${disabled}>Повторить проверку</button></div></details>`;
  });
  const siteList=!sites.length?'Список пуст. Добавьте сайты для проверки.':sites.length<=4?sites.join(''):sites.slice(0,4).join('')+`<details class="data-disclosure" data-disclosure-key="more-sites" ${state.disclosures['more-sites']?'open':''}><summary>Ещё ${sites.length-4} сайтов</summary><div class="disclosure-body">${sites.slice(4).join('')}</div></details>`;
  const dnsRows = (dns?.servers || []).map((s) => {
    const key = `${s.address}#${s.port}`, r = accessTests.dns.get(key);
    const role = [s.local && 'Системный резолвер', s.upstream && 'DNS профиля System'].filter(Boolean).join(' · ') || 'Статистика профиля System';
    return `<tr><td>${s.provider?`<b>${esc(s.provider)}</b><br>`:''}<b>${esc(s.address)}</b>${s.port !== 53 ? ' · порт ' + esc(s.port) : ''}<small>${role}</small></td>
      <td>${accessTests.current === key ? 'Проверяем…' : r?.udp ? `UDP · ${esc(dnsResultText(r.udp))} ${esc(r.udp.ip||"")}<br>TCP · ${esc(dnsResultText(r.tcp))} ${esc(r.tcp?.ip||"")}` : esc(dnsResultText(r))}${r?.checkedAt ? `<small>${checkedTime(r.checkedAt)}</small>` : ''}${dnsAdvice(r)?`<small class="warn">${dnsAdvice(r)}</small>`:''}</td>
      <td>${esc(probeMs(s.medianMs))} / ${esc(probeMs(s.avgMs))}${Number.isFinite(s.sent)&&Number.isFinite(s.replies)?`<small>Запросы · ${s.sent} · A · ${s.replies} · NX · ${s.negative??'—'}</small>${Number.isFinite(s.negative)&&s.sent>0&&s.sent>=s.replies+s.negative?`<small>Ответы · ${((s.replies+s.negative)*100/s.sent).toFixed(1)}% · без учтённого ответа · ${s.sent-s.replies-s.negative}</small>`:''}`:''}</td></tr>`;
  }).join('');
  return `${diagnosisSummary(dns)}<section class="panel"><div class="panel-title site-tools"><div><h2>Доступ к сервисам</h2><p>Проверки HTTPS по выбранным маршрутам. Правила устройств не меняются.</p></div>
    <button class="mini-button" data-sites-edit>Настроить сайты</button><button class="secondary-button" data-probe-all ${disabled}>Проверить все</button></div>${siteList}
    <p class="port-note">Проверка обращается к веб-адресу сервиса по HTTPS. Воспроизведение видео и доставка сообщений требуют отдельной проверки в приложении.</p></section>
    <section class="panel" id="dnsPanel"><div class="panel-title"><div><h2>DNS роутера</h2><p>Запрос записи A по UDP и TCP. Время ответа может включать попадание в кэш.</p></div>
    <select class="select-control dns-site" aria-label="Домен для проверки DNS" id="dnsSite" ${disabled}>${accessServices.filter(([id])=>directEnabled(id)).map(([id,,host])=>`<option value="${esc(id)}" ${id===accessTests.dnsSite?'selected':''}>${esc(host)}</option>`).join('')||'<option>Нет сайтов с прямой проверкой</option>'}</select>
    <button class="secondary-button" data-probe-dns ${disabled || (!accessTests.dnsSite || !dns?.canQuery || !dns.servers.length ? 'disabled' : '')}>Измерить DNS</button></div>
    <div class="table-wrap"><table class="data-table probe-table"><thead><tr><th>Сервер</th><th>Контрольный запрос</th><th>Медиана / среднее KeeneticOS</th></tr></thead><tbody>
    ${dnsRows || `<tr><td colspan="3">${dns?.readOk === false ? 'Не удалось прочитать профиль System в KeeneticOS.' : dns ? 'Система не сообщила адресов.' : 'Нет данных DNS.'}</td></tr>`}</tbody></table></div>
    <p class="port-note">A и NX — счётчики ответов KeeneticOS. Отрицательный ответ NX учитывается. Разница счётчиков не доказывает потерю пакетов. Системные адреса взяты из /etc/resolv.conf, статистика внешних DNS — из профиля System в KeeneticOS. Локальный прокси может ответить из кэша. Внешний сервер конкретного запроса за прокси не виден.</p>
    ${dns && !dns.canQuery ? '<p>Для прямого измерения DNS установите пакет Entware drill. Проверка HTTPS доступна через системный резолвер.</p>' : ''}</section>`;
}
async function runAccessTests(kind, selected = '') {
  if (accessTests.running) return;
  const isDns = kind === 'dns';
  const jobs = isDns ? (state.networkInfo?.dns?.servers || []).map(({address, port}) => [`${address}#${port}`, {address, port,service:accessTests.dnsSite}])
    : accessServices.filter(([id]) => kind === 'quick' ? quickIds.includes(id) : !selected || id === selected).map(([id]) => [id, {service:id, cached:kind === 'quick' && !selected, route:'pair'}]);
  const results = isDns ? accessTests.dns : accessTests.sites;
  if (isDns) results.clear();
  const refresh = () => { const quick = $('#quickSites'); if (quick) quick.innerHTML = quickSites(); const box = $('#accessDiagnostics'); if (box) box.innerHTML = accessDiagnostics(); };
  accessTests.running = kind;
  try {
    for (const [key, body] of jobs) {
      accessTests.current = key; refresh();
      try {
        const response=await api(isDns?'dns-probe':'service-probe',body);
        if(isDns){if(body.service===accessTests.dnsSite)results.set(key,{...response,checkedAt:Date.now()/1000});}
        else acceptPair({...response,service:key});
      }
      catch (error) { results.set(key, {error:error.message, checkedAt:Date.now()/1000}); if(!isDns) accessTests.comparisons.set(key,results.get(key)); }
    }
  } finally { accessTests.running = ''; accessTests.current = ''; refresh(); }
}

let dnsBenchmark = null;
let benchmarkTimer = null;
let benchmarkRequest = false;
let benchmarkError = '';
let dnsSettings = null;
let dnsSettingsError = '';
let dnsSettingsRequest = 0;
let dnsChanging = false;
const dnsTransports = ['UDP', 'TCP', 'DoH', 'DoT'];
const benchErrors = {timeout:'таймаут', tls:'ошибка TLS', connection:'сбой соединения', invalid:'нет корректной A-записи', http:'ошибка DoH', 'id-mismatch':'чужой ID ответа'};

function benchmarkStats(row) {
  const values = row.samples.filter(Number.isFinite).sort((a,b) => a-b);
  const mid = Math.floor(values.length/2);
  const median = values.length ? (values.length % 2 ? values[mid] : (values[mid-1]+values[mid])/2) : null;
  return { ...row, count:values.length, median };
}
function benchmarkMs(ms) { return ms === 0 ? '<1 мс' : `${ms.toLocaleString('ru-RU', {maximumFractionDigits:1})} мс`; }
function benchmarkAddress(row) {
  if (row.protocol === 'DoH') return row.doh;
  if (row.protocol === 'DoT') return row.dot;
  return row.ip;
}
function drawDnsBenchmark() {
  const box = $('#dnsBenchmark');
  if (box) box.innerHTML = benchmarkMarkup();
}
async function loadDnsSettings() {
  const request = ++dnsSettingsRequest;
  try {
    const result = await api('dns-settings');
    if (request !== dnsSettingsRequest) return;
    dnsSettings = result; dnsSettingsError = '';
  } catch (error) {
    if (request !== dnsSettingsRequest) return;
    dnsSettings = null; dnsSettingsError = error.message;
  }
  drawDnsBenchmark();
}
function dnsControl(entry, verified) {
  if (!entry) return '';
  const labels = {configured:'Настроен в Keenetic', 'configured-scoped':'Настроен в Keenetic · есть отдельное правило', scoped:'Есть отдельное правило', active:'Активен в System'};
  if (labels[entry.state]) return `<small>${labels[entry.state]}</small>`;
  const remove = entry.state === 'managed';
  if (!remove && (entry.state !== 'available' || !verified)) return '';
  return `<button class="mini-button" data-dns-change="${remove ? 'remove' : 'add'}" data-ip="${esc(entry.ip)}" data-kind="${esc(entry.kind)}" ${dnsChanging ? 'disabled' : ''}>${remove ? 'Убрать' : 'Добавить'}</button>`;
}
async function changeDns(button) {
  if (dnsChanging) return;
  const {ip, kind, dnsChange:operation} = button.dataset;
  const row = dnsBenchmark?.report?.rows?.find(r => r.ip === ip && (kind === 'DNS' || r.protocol === kind));
  const address = kind === 'DoH' ? row?.doh : kind === 'DoT' && row ? `${ip}:853 · ${row.dot}` : ip;
  const impact = kind === 'DNS' ? '' : operation === 'add'
    ? '\nПервый шифрованный DNS меняет выбор серверов для системного профиля Keenetic.'
    : '\nПосле удаления последнего шифрованного DNS Keenetic может перейти на обычные серверы.';
  if (!window.confirm(`${operation === 'add' ? 'Добавить' : 'Убрать'} ${kind} ${row?.name || ''} для системного профиля?\n${address || ip}${impact}`)) return;
  dnsChanging = true; drawDnsBenchmark();
  try {
    await api('dns-setting', {ip, kind, operation, confirmed:true});
    showToast(`DNS ${operation === 'add' ? 'добавлен' : 'удалён'}. Роутер разрешил контрольное имя.`);
  } catch (error) { showToast(error.message, true); }
  finally {
    await Promise.all([loadDnsSettings(), loadNetworkInfo()]);
    dnsChanging = false; drawDnsBenchmark();
  }
}
function benchmarkMarkup() {
  const report = dnsBenchmark?.report;
  const running = report?.state === 'running';
  const rows = (report?.rows || []).map(benchmarkStats);
  const missing = dnsBenchmark?.missing || [];
  const status = running ? `Проверено ${rows.length} из ${report.total}. Замер продолжится при закрытии вкладки.`
    : report?.state === 'done' ? `Завершено ${checkedTime(report.finishedAt)}.`
    : report?.state === 'unsaved' ? 'Замер завершён, но запись на накопитель Entware не удалась. Проверьте место и доступность записи, затем повторите замер.'
    : report?.state === 'interrupted' ? 'Замер прервался. Запустите сравнение повторно.' : 'Замер ещё не выполнялся.';
  const suggestions = report?.state === 'done' ? dnsTransports.map((p) => {
    const best = rows.filter(r => r.protocol === p && r.count === 3).sort((a,b) => a.median-b.median)[0];
    const current = best && (p === 'UDP' || p === 'TCP') && state.networkInfo?.dns?.servers?.some(s => s.upstream && s.address === best.ip && s.port === 53);
    return `<div><dt>${p}</dt><dd>${best ? `<b>${esc(best.name)} · ${esc(benchmarkMs(best.median))}</b><small>${esc(best.profile)}${current ? ' · адрес уже настроен' : ''}</small><code>${esc(benchmarkAddress(best))}</code>` : 'Нет кандидата с 3 из 3 ответов'}</dd></div>`;
  }).join('') : '';
  const providerNames = [...new Set(rows.map(r => r.name))];
  const grid = providerNames.map(name => {
    const providerRows = rows.filter(r => r.name === name);
    return `<tr><td><b>${esc(name)}</b><small>${esc(providerRows[0].profile)}</small></td>${dnsTransports.map(p => {
      const row = providerRows.find(r => r.protocol === p);
      if (!row) return '<td>—</td>';
      const errors = [...new Set(row.samples.filter(s => typeof s === 'string').map(s => benchErrors[s] || s))];
      const kind = p === 'UDP' ? 'DNS' : p;
      const entry = dnsSettings?.entries.find(e => e.ip === row.ip && e.kind === kind);
      return `<td>${row.count ? esc(benchmarkMs(row.median)) : '—'}<small>${row.count}/3${errors.length ? ' · ' + esc(errors.join(', ')) : ''}</small>${dnsControl(entry, report.state === 'done' && row.count === 3)}</td>`;
    }).join('')}</tr>`;
  }).join('');
  const otherManaged = (dnsSettings?.entries || []).filter(e => e.state === 'managed' &&
    !rows.some(r => r.ip === e.ip && r.protocol === (e.kind === 'DNS' ? 'UDP' : e.kind)));
  return `<section class="panel"><div class="panel-title"><div><h2>Сравнение публичных DNS</h2><p>10 провайдеров · UDP, TCP, DoH и DoT · запросы с роутера</p></div>
    <button class="secondary-button" data-start-dns-benchmark ${running || benchmarkRequest || !dnsBenchmark || missing.length ? 'disabled' : ''}>${running ? 'Идёт замер…' : 'Сравнить DNS'}</button></div>
    <p class="port-note">${esc(status)}</p>${benchmarkError ? `<p>${esc(benchmarkError)} <button class="mini-button" data-read-dns-benchmark>Обновить</button></p>` : ''}
    ${missing.length ? `<p>Недоступны компоненты: ${esc(missing.join(', '))}. Проверьте пакеты Entware knot-dig, drill, flock и ca-bundle.</p>` : ''}
    ${dnsSettingsError ? `<p>${esc(dnsSettingsError)} <button class="mini-button" data-read-dns-settings>Обновить настройки</button></p>` : ''}
    ${dnsSettings && rows.length ? `<p class="port-note">Добавление и удаление — в таблице по провайдерам. Обычный DNS выбирается в колонке UDP. Доступ к настройкам: ${dnsSettings.mode === 'RCI' ? 'RCI по токену' : 'локальный ndmc'}.</p>` : ''}
    ${otherManaged.map(e => `<p>${esc(e.kind)} · ${esc(e.ip)} ${dnsControl(e, false)}</p>`).join('')}
    ${suggestions ? `<h3>Самые быстрые с тремя успешными ответами</h3><dl class="probe-details dns-winners">${suggestions}</dl>` : ''}
    <p class="port-note">Для каждого протокола сравнивается медиана трёх запросов A: github.com, example.com и ya.ru. Каждый запрос открывает новое соединение для TCP и шифрованных протоколов. DNS-кэш провайдера может повлиять на результат.</p>
    ${rows.length ? `<details class="data-disclosure" data-disclosure-key="dns-bench-table" ${state.disclosures['dns-bench-table'] ? 'open' : ''}><summary>Результаты по провайдерам · ${providerNames.length}</summary><div class="disclosure-body"><div class="table-wrap"><table class="data-table probe-table"><thead><tr><th>Провайдер</th>${dnsTransports.map(p=>`<th>${p}</th>`).join('')}</tr></thead><tbody>${grid}</tbody></table></div></div></details>` : ''}</section>`;
}
async function refreshDnsBenchmark(start = false) {
  if (benchmarkRequest) return;
  clearTimeout(benchmarkTimer);
  benchmarkRequest = true;
  const draw = () => { const el = $('#dnsBenchmark'); if (el) el.innerHTML = benchmarkMarkup(); };
  if (start) draw();
  try {
    dnsBenchmark = start ? await api('dns-benchmark-start', {}) : await api('dns-benchmark');
    benchmarkError = '';
  } catch (error) { benchmarkError = error.message; }
  finally {
    benchmarkRequest = false;
    draw();
    if (dnsBenchmark?.report?.state === 'running' && !document.hidden && state.view === 'network') {
      benchmarkTimer = setTimeout(() => {
        if (!document.hidden && state.view === 'network') refreshDnsBenchmark();
      }, benchmarkError ? 8000 : 3000);
    }
  }
}

function networkView() {
  const info = state.networkInfo || { clients: [], routes: [] };
  const clients = info.clients || []; const routes = info.routes || [];
  const networkEvents = (availability?.events || []).filter((item) => item.type === 'network').slice(0, 30).map((item) => `<div class="log-item"><span class="log-time">${esc(new Date(item.time * 1000).toLocaleString('ru-RU'))}</span><span class="log-message">${esc(item.address)} · ${item.ok ? `доступен${item.ms != null ? ` · ${item.ms} мс` : ''}` : 'нет ответа'}</span></div>`).join('');
  return `<div id="accessDiagnostics">${accessDiagnostics()}</div><div id="dnsBenchmark">${benchmarkMarkup()}</div><section class="panel" id="pathPanel"><div class="panel-title"><div><h2>Маршрут и связь</h2><p>Путь IPv4 от роутера. Правила клиентов и перенаправление Mihomo могут отличаться.</p></div></div>
    <div class="toolbar"><input id="networkProbeTarget" class="select-control" value="${esc(networkProbe?.target || '1.1.1.1')}" aria-label="IPv4 для проверки"><button class="secondary-button" data-network-probe ${networkProbe?.busy?'disabled':''}>${networkProbe?.busy?'Проверяем…':'Проверить'}</button></div>
    <div id="pathResult">${pathResult(networkProbe)}</div></section><div class="metric-grid network-metrics"><article class="metric-card"><div class="metric-top"><span>Адреса LAN</span><span class="metric-icon green">⌘</span></div><strong>${clients.length}</strong><div class="metric-foot">Записи ARP на мостах brN</div></article><article class="metric-card"><div class="metric-top"><span>Маршруты</span><span class="metric-icon">↗</span></div><strong>${routes.length}</strong><div class="metric-foot">Основные маршруты и мосты brN</div></article></div>
    <details class="data-disclosure" data-disclosure-key="network-events" ${state.disclosures['network-events'] ? 'open' : ''}><summary><span>История проверок связи</span><span class="disclosure-action">Развернуть</span></summary><div class="disclosure-body"><div class="log-list">${networkEvents || 'Проверок пока нет. Фоновая история включается в разделе «Сервисы».'}</div></div></details>${deviceList(clients)}
    <details class="data-disclosure" data-disclosure-key="network-routes"><summary><span>Показать основные маршруты · ${routes.length}</span><span class="disclosure-action">Развернуть</span></summary><div class="disclosure-body"><div class="route-list">${routes.map((route) => `<code>${esc(route)}</code>`).join('') || '<span class="muted">Маршруты не найдены.</span>'}</div></div></details>
    <p class="port-note">Список ARP не является полным реестром подключённых клиентов: спящие устройства могут временно исчезать. WAN-соседи и длинный список провайдерских маршрутов скрыты.</p>`;
}
function historyChart(history, field, label, unit, color, divisor = 1) {
  const points = history.map(item => Number.isFinite(item[field]) ? item[field] / divisor : null);
  const values = points.filter((value) => Number.isFinite(value));
  if (!values.length) return `<article class="history-card"><div class="history-card-head"><b>${label}</b><span>Нет замеров</span></div></article>`;
  const min = Math.min(...values); const max = Math.max(...values); const span = max - min || 1;
  const start = history[0].time, duration = Math.max(1, history.at(-1).time - start);
  const maxGap = (historyStatus.enabled ? 300 : 60) * 1.75;
  const path = [];
  const bucket = i => Math.floor((history[i].time - start) * 100 / duration);
  let first = 0;
  while (first < points.length) {
    if (points[first] === null) { first++; continue; }
    let end = first + 1, low = first, high = first;
    while (end < points.length && points[end] !== null && history[end].time - history[end - 1].time <= maxGap && bucket(end) === bucket(first)) {
      if (points[end] < points[low]) low = end;
      if (points[end] > points[high]) high = end;
      end++;
    }
    const segmentStart = first === 0 || points[first - 1] === null || history[first].time - history[first - 1].time > maxGap;
    for (const i of [...new Set([first, low, high, end - 1])].sort((a,b) => a-b)) {
      const xy = `${Math.round((history[i].time - start) * 320 / duration)},${76 - Math.round((points[i] - min) * 64 / span)}`;
      path.push(segmentStart && i === first ? `M${xy}l0,0` : `L${xy}`);
    }
    first = end;
  }
  const latest = points.at(-1);
  return `<article class="history-card"><div class="history-card-head"><b>${label}</b><span>${latest === null ? '—' : latest.toFixed(field === 'temperature' ? 0 : 1) + ' ' + unit}</span></div><svg class="history-chart" viewBox="0 0 320 88" role="img" aria-label="${label}: история замеров"><path class="chart-grid" d="M0 12H320 M0 44H320 M0 76H320"></path><path d="${path.join(' ')}" fill="none" stroke="${color}" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"></path></svg><div class="history-range"><span>мин. ${min.toFixed(1)} ${unit}</span><span>макс. ${max.toFixed(1)} ${unit}</span></div></article>`;
}
function historyView(data) {
  const history = (state.history || []).filter(item => Number.isFinite(item?.time)).sort((a,b) => a.time-b.time);
  const latest = history.at(-1);
  return `<div class="section-head"><div><h2>Сбор показателей</h2><p>${history.length} замеров · ${historyStatus.enabled ? 'каждые 5 минут на USB' : 'при открытом разделе в RAM'}</p></div><span class="count-chip">${latest ? `Последний ${fmtAge(Math.max(0, Math.floor(Date.now() / 1000) - latest.time))}` : 'Нет данных'}</span></div><section class="panel"><p>${historyStatus.enabled ? `Фоновый сбор включён. Cron ${historyStatus.cronRunning ? 'работает' : 'остановлен — сбор не выполняется'}.` : 'Фоновый сбор выключен.'}</p><button class="secondary-button" data-history-toggle="${historyStatus.enabled ? 'off' : 'on'}">${historyStatus.enabled ? 'Выключить фоновый сбор' : 'Включить фоновый сбор'}</button><p class="port-note">Фоновый сбор использует cron и хранит не более 2016 замеров на USB. Сетевой график использует br0. Пропуски показаны разрывами.${latest ? ` Период с ${checkedTime(history[0].time)} по ${checkedTime(latest.time)}.` : ''}</p></section><div class="history-grid">${historyChart(history, 'cpu', 'CPU', '%', '#6ee5a8')}${historyChart(history, 'memory', 'Использование памяти', '%', '#7bbaf0')}${historyChart(history, 'availableMb', 'Доступно памяти', 'МБ', '#56d0c0')}${historyChart(history, 'swapUsedMb', 'Занято в swap', 'МБ', '#c19bdd')}${historyChart(history, 'temperature', 'Температура', '°C', '#f3bd69')}${historyChart(history, 'rx', 'Приём', 'КБ/с', '#9c8bf4', 1024)}${historyChart(history, 'tx', 'Передача', 'КБ/с', '#56d0c0', 1024)}</div>`;
}
function filesView() {
  const f = fileState;
  const volumes = f.volumes.map((name) => `<option value="${esc(name)}" ${name === f.volume ? 'selected' : ''}>${esc(name)}</option>`).join('');
  const rows = f.entries.map((entry) => `<tr ${entry.kind === 'directory' ? `data-folder="${esc(entry.name)}"` : entry.kind === 'file' ? `draggable="true" data-drag-name="${esc(entry.name)}"` : ''}><td class="mono">${entry.kind === 'directory' ? `<button class="mini-button" data-file-dir="${esc(entry.name)}" ${f.loading ? 'disabled' : ''}>▸ ${esc(entry.name)}</button>` : esc(entry.name)}</td><td>${entry.kind === 'directory' ? 'Папка' : entry.kind === 'file' ? 'Файл' : entry.kind === 'link' ? 'Ссылка' : 'Другое'}</td><td>${entry.kind === 'file' ? `${Math.ceil(entry.size / 1024)} КБ` : '—'}</td><td><div class="update-actions">${entry.kind === 'directory' ? `<button class="mini-button" ${f.loading ? 'disabled' : ''} data-file-dir="${esc(entry.name)}">Открыть</button>` : entry.kind === 'file' ? `<button class="mini-button" ${f.loading ? 'disabled' : ''} data-file-open="${esc(entry.name)}">Просмотр</button><button class="mini-button" data-file-download="${esc(entry.name)}">Скачать</button>${entry.name.endsWith('.tar.gz') ? `<button class="mini-button" ${f.loading ? 'disabled' : ''} data-backup-preview="${esc(entry.name)}">Восстановление</button>` : ''}` : '—'}</div></td></tr>`).join('');
  const editor = f.editor ? `<section class="panel"><div class="panel-title"><div><h2>Редактор</h2><p>${esc(f.editor.path)}${f.editor.dirty ? ' · есть несохранённые изменения' : ''}</p></div><button class="secondary-button" ${f.loading ? 'disabled' : ''} data-file-close>Закрыть</button></div><textarea aria-label="Содержимое файла" ${f.loading ? 'readonly' : ''} id="fileEditor" class="file-editor" spellcheck="false">${esc(f.editor.text)}</textarea><div class="update-actions"><button class="primary-button" data-file-save ${f.loading ? 'disabled' : ''}>Сохранить</button></div></section>` : '';
  const restore = f.restore ? `<section class="panel"><div class="panel-title"><div><h2>Восстановление конфигураций</h2><p>${esc(f.restore.path)} · выберите файлы</p></div><button class="secondary-button" data-backup-close>Закрыть</button></div><div class="backup-actions">${f.restore.files.map((item) => `<label class="backup-option"><input type="checkbox" data-restore-entry="${esc(item.entry)}" ${f.restore.selected.includes(item.entry) ? 'checked' : ''}><span><b>${esc(item.target)}</b><small>${esc(item.entry)}</small></span></label>`).join('') || '<p>Подходящих файлов конфигурации в архиве нет.</p>'}</div><button class="primary-button" data-backup-restore ${!f.restore.files.length || f.loading ? 'disabled' : ''}>Восстановить выбранные</button><p class="port-note">Перед заменой текущие файлы копируются на USB. Службы автоматически не перезапускаются.</p></section>` : '';
  const disk = f.storage;
  return `<div class="section-head"><div><h2>USB-накопители</h2><p>Доступ к подключённым разделам роутера</p></div><button class="secondary-button" data-files-refresh ${f.loading ? 'disabled' : ''}>Обновить</button></div><section class="panel"><div class="panel-title"><div><h2>Состояние Entware-накопителя</h2><p>${disk ? `${esc(disk.device)} · ${esc(disk.model || 'модель не определена')} · ${disk.readOnly ? 'только чтение' : 'чтение и запись'}` : 'Данные ещё не получены'}</p></div><button class="secondary-button" data-storage-health>Проверить накопитель</button></div>${disk ? `<p class="port-note">${esc(disk.df)}</p><details class="data-disclosure"><summary>SMART и сообщения ядра</summary><div class="disclosure-body"><pre class="file-editor">${esc(disk.smart)}\n${esc(disk.errors.join('\n') || 'Сообщений об ошибках в последних записях ядра нет.')}</pre></div></details>` : ''}</section><section class="panel" data-explorer><p class="port-note">Это доступ к файлам накопителя от root через панель; права пользователей SMB здесь не применяются. Символические ссылки не открываются.</p><div class="toolbar"><label>Накопитель <select ${f.loading ? 'disabled' : ''} id="fileVolume" class="select-control">${volumes || '<option value="">Накопители не найдены</option>'}</select></label><button class="secondary-button" data-file-up ${!f.path || f.loading ? 'disabled' : ''}>На уровень выше</button><button class="secondary-button" data-file-mkdir ${!f.volume || f.loading ? 'disabled' : ''}>Создать папку</button><label class="secondary-button">Загрузить файлы <input multiple id="fileUpload" type="file" ${!f.volume || f.loading ? 'disabled' : ''}></label></div><nav class="file-tools" aria-label="Путь">${['USB', ...f.path.split('/').filter(Boolean)].map((part,i) => `<button class="mini-button" data-depth="${i}" ${f.loading ? 'disabled' : ''}>${i ? '› ' : ''}${esc(part)}</button>`).join('')}</nav><div class="file-tools drop-tools"><span>Перетащите файлы сюда или на строку папки</span><strong data-download-zone>↓ Перетащите файл из списка для скачивания</strong></div><p class="update-hint">Загрузка до 128 МБ частями · редактор текстовых файлов до 512 КБ <span id="uploadProgress">${esc(f.uploadProgress || '')}</span></p><div class="toolbar"><label>Поиск <input id="fileSearch" class="select-control" value="${esc(f.query)}" placeholder="Имя файла"></label><button class="secondary-button" ${f.loading ? 'disabled' : ''} data-file-search>Найти</button><label>Сортировка <select ${f.loading ? 'disabled' : ''} id="fileSort" class="select-control"><option value="name" ${f.sort === 'name' ? 'selected' : ''}>По имени</option><option value="size" ${f.sort === 'size' ? 'selected' : ''}>По размеру</option><option value="kind" ${f.sort === 'kind' ? 'selected' : ''}>По типу</option></select></label></div>${f.error ? `<p class="update-hint">${esc(f.error)}</p>` : ''}<div class="table-wrap"><table class="data-table"><thead><tr><th>Имя</th><th>Тип</th><th>Размер</th><th>Действие</th></tr></thead><tbody>${rows || `<tr><td class="table-empty" colspan="4">${f.loading ? 'Загрузка…' : 'Ничего не найдено.'}</td></tr>`}</tbody></table></div><div class="update-actions"><button class="mini-button" data-file-page="${f.page - 1}" ${f.page <= 1 || f.loading ? 'disabled' : ''}>Назад</button><span>Страница ${f.page} · найдено ${f.total}</span><button class="mini-button" data-file-page="${f.page + 1}" ${f.page * 50 >= f.total || f.loading ? 'disabled' : ''}>Далее</button></div><p class="port-note">Загрузка файла с существующим именем блокируется.</p></section>${editor}${restore}`;
}
function filePath(name) { return fileState.path ? `${fileState.path}/${name}` : name; }
function canLeaveEditor() { return !fileState.editor?.dirty || window.confirm('Есть несохранённые изменения. Закрыть редактор?'); }
async function loadFiles(refreshVolumes = false) {
  const f = fileState; f.loading = true; f.error = ''; if (state.view === 'files') render();
  try {
    if (refreshVolumes) { f.volumes = await api('files-volumes', {}); if (!f.volumes.includes(f.volume)) { f.volume = f.volumes[0] || ''; f.path = ''; } }
    const result = f.volume ? await api('files-list', { volume: f.volume, path: f.path, query: f.query, sort: f.sort, page: f.page }) : { entries: [], total: 0 };
    f.entries = result.entries; f.total = result.total; f.page = result.page || 1;
  } catch (error) { f.entries = []; f.total = 0; f.error = error.message; }
  finally { f.loading = false; if (state.view === 'files') render(); }
}
async function loadStorageHealth() {
  try { fileState.storage = await api('storage-health'); if (state.view === 'files') render(); }
  catch (error) { showToast(`Накопитель: ${error.message}`, true); }
}
function pathResult(p){
  if(!p)return '<p class="port-note">По кнопке проверим путь и отправим по одному ping к шлюзу и адресу.</p>';
  if(p.error)return `<p class="warn">${esc(p.error)}</p>`;
  if(p.busy)return '';
  const path=[p.source||'Роутер',p.device,p.gateway,p.target].filter(Boolean).join(' → ');
  return `<p class="path-result">${esc(p.device?path:'Маршрут не определён · '+p.target)}${p.table?' · таблица '+esc(p.table):''}</p>
    <p class="port-note">${checkedTime(p.checkedAt)} · ${(p.probes||[]).map(r=>esc(r.address)+' · '+(r.ok?(r.ms==null?'есть ответ':probeMs(r.ms)):'нет ответа ICMP')).join(' / ')}</p>
    ${p.probes?.some(r=>!r.ok)?'<p class="port-note">Устройство может не отвечать на ping. Сверьте с результатом HTTPS.</p>':''}`;
}
async function probeNetwork() {
  if(networkProbe?.busy)return;
  const target=$('#networkProbeTarget')?.value.trim()||'';
  const button=$('[data-network-probe]');
  networkProbe={target,busy:true};
  button.disabled=true;button.textContent='Проверяем…';$('#pathResult').textContent='';
  try { networkProbe = { target, ...await api('network-probe', { target }) }; }
  catch (error) { networkProbe = { target, error: error.message }; }
  const current=$('[data-network-probe]');
  if(current){current.disabled=false;current.textContent='Проверить';$('#pathResult').innerHTML=pathResult(networkProbe);}
}
async function openFile(name) {
  if (!canLeaveEditor()) return;
  const f = fileState, path = filePath(name); f.loading = true; render();
  try {
    const data = await api('files-read', { volume: f.volume, path });
    const bytes = Uint8Array.from(atob(data.data), (char) => char.charCodeAt(0));
    if (bytes.includes(0)) throw new Error('Это двоичный файл. Используйте скачивание.');
    const text = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(bytes);
    const crlf = text.includes('\r\n') && !text.replace(/\r\n/g, '').includes('\n');
    f.editor = { path, text, crlf, hash: data.hash, dirty: false };
  } catch (error) { showToast(`Открытие: ${error.message}`, true); }
  finally { f.loading = false; if (state.view === 'files') render(); }
}
function encodeFile(bytes) {
  let binary = ''; for (let i = 0; i < bytes.length; i += 16384) binary += String.fromCharCode(...bytes.subarray(i, i + 16384));
  return btoa(binary);
}
async function writeFile(path, bytes, hash = '') {
  if (bytes.length > 2097152) throw new Error('Размер файла превышает 2 МБ.');
  return api('files-write', { volume: fileState.volume, path, hash, data: encodeFile(bytes) }, '&file-write=1');
}
async function saveFile() {
  const f = fileState, editor = f.editor; if (!editor || f.loading) return;
  const bytes = new TextEncoder().encode(editor.crlf ? editor.text.replace(/\r?\n/g, '\r\n') : editor.text);
  if (bytes.length > 524288) return showToast('Размер текста превышает 512 КБ.', true);
  f.loading = true; render();
  try {
    const result = await writeFile(editor.path, bytes, editor.hash);
    editor.hash = result.hash; editor.dirty = false; showToast('Файл сохранён.');
    await loadFiles();
  } catch (error) { showToast(`Сохранение: ${error.message}`, true); }
  finally { f.loading = false; if (state.view === 'files') render(); }
}
let draggedFile = '';
function resetDrag() {
  draggedFile = '';
  document.querySelectorAll('.drop-active').forEach(el => el.classList.remove('drop-active'));
}
document.addEventListener('dragstart', event => {
  const row = event.target.closest('[data-drag-name]');
  if (!row || fileState.loading) return;
  draggedFile = row.dataset.dragName;
  event.dataTransfer.setData('text/plain', draggedFile);
  event.dataTransfer.effectAllowed = 'copy';
});
document.addEventListener('dragend', resetDrag);
document.addEventListener('dragleave', e => {
  if (!e.relatedTarget) document.querySelector('.drop-active')?.classList.remove('drop-active');
});
document.addEventListener('dragover', e => {
  if (state.view !== 'files' || (!draggedFile && !e.dataTransfer.types.includes('Files'))) return;
  e.preventDefault();
  const target = e.target.closest(draggedFile ? '[data-download-zone]' : '[data-folder], [data-explorer]');
  const active = document.querySelector('.drop-active');
  if (active !== target) active?.classList.remove('drop-active');
  if (!fileState.loading && target) target.classList.add('drop-active');
  e.dataTransfer.dropEffect = target && !fileState.loading ? 'copy' : 'none';
});
document.addEventListener('drop', e => {
  if (state.view !== 'files' || (!draggedFile && !e.dataTransfer.types.includes('Files'))) return;
  e.preventDefault();
  const name = draggedFile;
  resetDrag();
  if (fileState.loading || !e.target.closest('[data-explorer]')) return;
  if (name) {
    if (e.target.closest('[data-download-zone]')) downloadFile(name);
    return;
  }
  if ([...e.dataTransfer.items].some(item => item.webkitGetAsEntry?.()?.isDirectory)) return showToast('Выберите файлы внутри папки.', true);
  uploadFiles([...e.dataTransfer.files], e.target.closest('[data-folder]')?.dataset.folder);
});
async function uploadFiles(files, folder) {
  const f = fileState;
  if (f.loading || !files.length || !f.volume) return;
  const base = folder ? filePath(folder) : f.path;
  f.loading = true; f.uploadProgress = 'Подготовка'; render();
  let done = 0, firstError = '';
  try {
    for (const [i,file] of files.entries()) {
      try { await uploadFile(file, base ? base + '/' + file.name : file.name, `${i+1}/${files.length} · ${file.name}`); done++; }
      catch (error) { firstError ||= file.name + ' · ' + error.message; }
    }
    showToast(`Загружено ${done} из ${files.length} в /${base} ${firstError}`, Boolean(firstError));
  } finally { f.uploadProgress = ''; await loadFiles(); }
}
async function uploadFile(file, path, label) {
  const f = fileState, volume = f.volume; let started = false, uploadId = '';
  try {
    if (file.size > 134217728) throw new Error('Размер файла превышает 128 МБ.');
    const random = new Uint8Array(16); crypto.getRandomValues(random); uploadId = [...random].map((n) => n.toString(16).padStart(2, '0')).join('');
    await api('files-upload-start', { volume, path, uploadId, size: file.size }); started = true;
    for (let offset = 0; offset < file.size;) {
      const bytes = new Uint8Array(await file.slice(offset, offset + 524288).arrayBuffer());
      const result = await api('files-upload-chunk', { volume, path, uploadId, offset, data: encodeFile(bytes) }, '&file-write=1');
      if (result.offset !== offset + bytes.length) throw new Error('Неожиданный размер загруженной части.');
      offset = result.offset; f.uploadProgress = `${label} · ${Math.round(offset / file.size * 100)}%`;
      const progress = $('#uploadProgress'); if (progress) progress.textContent = f.uploadProgress;
    }
    await api('files-upload-finish', { volume, path, uploadId }); started = false;
  } catch (error) { if (started) await api('files-upload-abort', { volume, path, uploadId }).catch(() => {}); throw error; }
}
let downloading = false;
async function downloadFile(name) {
  if (downloading) return showToast('Дождитесь завершения скачивания.', true);
  downloading = true;
  const request = { action: 'files-download', volume: fileState.volume, path: filePath(name) };
  try {
    const handle = window.showSaveFilePicker ? await window.showSaveFilePicker({ suggestedName: name }) : null;
    await fetchWithTimeout('/cgi-bin/api.sh', {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(request), cache: 'no-store',
    }, 300000, async (response) => {
      if (!response.ok) {
        const payload = await response.json().catch(() => ({}));
        throw new Error(payload.error || `HTTP ${response.status}`);
      }
      if (handle) {
        await response.body.pipeTo(await handle.createWritable());
        return;
      }
      const url = URL.createObjectURL(await response.blob());
      const anchor = document.createElement('a');
      anchor.href = url; anchor.download = name;
      anchor.click();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
    });
  } catch (error) {
    if (error.name !== 'AbortError') showToast(`Скачивание: ${error.message}`, true);
  } finally { downloading = false; }
}
async function makeFileDirectory() {
  const name = window.prompt('Имя новой папки:'); if (!name) return;
  if (name.includes('/') || name.includes('\\') || name === '.' || name === '..') return showToast('Недопустимое имя папки.', true);
  try { await api('files-mkdir', { volume: fileState.volume, path: filePath(name) }); showToast('Папка создана.'); await loadFiles(); }
  catch (error) { showToast(`Создание папки: ${error.message}`, true); }
}
async function previewBackup(name) {
  const f = fileState, path = filePath(name), volume = f.volume; f.loading = true; render();
  try { const result = await api('backup-inspect', { volume, path }); f.restore = { ...result, volume, path, selected: [] }; }
  catch (error) { showToast(`Архив: ${error.message}`, true); }
  finally { f.loading = false; if (state.view === 'files') render(); }
}
async function restoreBackup() {
  const f = fileState, restore = f.restore; if (!restore || !restore.selected.length) return showToast('Выберите файлы для восстановления.', true);
  if (!window.confirm(`Восстановить выбранные конфигурации (${restore.selected.length})? Перед заменой текущие файлы будут сохранены на USB.`)) return;
  f.loading = true; render();
  try {
    const result = await api('backup-restore', { volume: restore.volume, path: restore.path, hash: restore.hash, files: restore.selected }, '&restore=1');
    f.restore = null; window.alert(`Восстановлено файлов: ${result.count}. Резервная копия предыдущих версий: ${result.backup}`);
  } catch (error) { showToast(`Восстановление: ${error.message}`, true); }
  finally { f.loading = false; if (state.view === 'files') render(); }
}
let ownerInfo=null;
function ownerCard(){
  const o=ownerInfo;
  if (!o) return '<section class="panel">Загрузка настроек владельца…</section>';
  const field=(title,key,value='',type='text',hint='')=>`<label>${title}<input autocomplete="off" type="${type}" class="select-control" name="${key}" value="${esc(value)}" placeholder="${esc(hint)}"></label>`;
  const modes=[['off','Только вручную'],['check','Проверять в 04:24'],['apply','Автоустановка в 04:24']];
  return `<section class="panel"><div class="panel-title"><div><h2>Настройки владельца</h2><p>Telegram · ${o.enabled?'включён':o.configured?'выключен':'не настроен'} · Порт панели 4173</p></div><button class="mini-button" data-audit-refresh>Повторить поиск</button></div>
  <details class="data-disclosure" data-disclosure-key="owner" ${state.disclosures.owner?'open':''}><summary>Обновления, сеть и подключение бота</summary><div class="disclosure-body">
  <p>Изменения применяются после подтверждения в браузере. Для ввода новых токенов Telegram и RCI откройте панель через HTTPS или защищённый localhost.</p>
  <form id="ownerForm" autocomplete="off"><div class="owner-grid">
  ${field('Репозиторий GitHub','repo',panelRelease?.repo||'Jhonny-2005/KeeneticControl')}
  <label>Обновления панели<select class="select-control" name="mode">${modes.map(([k,t])=>`<option value="${k}" ${k===(panelRelease?.mode||'check')?'selected':''}>${t}</option>`).join('')}</select></label>
  ${field('IPv4 домашней сети (br0)','lan',o.lan)}${field('Домен KeenDNS / CrazeDNS без https://','remote',o.remote)}
  ${field('Группа Mihomo','group',o.group,'text','Автоопределение')}
  ${field('Локальный TCP-туннель Telegram','port',o.port,'text','Авто · 0 для прямого доступа')}
  </div><p>Используйте только доверенный репозиторий. При автоустановке его код запускается от root. Для KeenDNS / CrazeDNS включите парольную защиту на роутере.</p>
  <div class="domain-setup event-overview"><h4>Домен приложения</h4>
    <div class="event-topics"><button type="button" class="mini-button" data-domain-read>Считать домен роутера</button>
    <output role="status"></output></div>
    <div class="event-topics"><input class="select-control" aria-label="Поддомен панели" maxlength="63" data-domain-label value="monitor">
    <button class="mini-button" type="button" disabled data-domain-use>Подставить адрес панели</button></div>
    <p>В разделе «Доменное имя» роутера добавьте доступ к веб-приложению на этом роутере по HTTP, порт 4173. Включите HTTPS и обязательную авторизацию. Затем сохраните адрес панели. Подстановка адреса не открывает доступ из интернета.</p>
    <a class="text-link" href="https://${esc(o.lan)}/" target="_blank" rel="noopener noreferrer">Открыть настройки роутера в локальной сети ↗</a></div>
  <button class="primary-button" value="settings">Сохранить настройки панели</button>
  <h3>Управление DNS · ${o.rci?'RCI':'ndmc'}</h3>
  <div class="owner-grid">${field('Новый токен RCI для локального API','rciToken','','password','Необязательно')}</div>
  <div class="update-actions"><button class="mini-button" value="rci">Проверить и сохранить RCI</button>${o.rci?'<button class="mini-button" value="ndmc">Убрать токен и использовать ndmc</button>':''}</div>
  <h3>Личный Telegram-бот</h3><p>Создайте отдельного бота командой /newbot у <a href="https://t.me/BotFather" target="_blank" rel="noopener noreferrer">@BotFather</a>. Новый токен сбрасывает привязку. Для включения существующего бота оставьте поле пустым.</p>
  <div class="owner-grid">${field('Новый токен BotFather','token','','password','Сохранённый токен не показывается')}</div>
  <div class="update-actions"><button class="primary-button" value="bot">Подключить или включить</button>${o.configured?'<button class="mini-button" value="pair">Сменить чат</button><button class="mini-button" value="disable">Выключить бота</button>':''}</div>
  <output id="ownerResult" aria-live="polite"></output></form>
  <p>Обнаружено при последней проверке</p><div class="owner-list">${(Array.isArray(o.found)?o.found:[]).map(line=>`<code>${esc(line.replace(/ 0$/,''))}</code>`).join('')}</div>
  </div></details></section>`;
}
function confirmedOwnerChange(op,f,owner,release) {
  let question;
  const body={op,confirmed:true};
  switch(op) {
    case 'settings': {
      const {repo,mode,lan,remote,group,port}=f;
      Object.assign(body,{repo,mode,lan,remote,group,port});
      question='Сохранить настройки панели и сети?';
      if (lan!==owner.lan) question+=`\nПанель перезапустится по адресу ${lan}:4173.`;
      if (remote!==(owner.remote||'')) question+=`\nKeenDNS / CrazeDNS: ${remote || 'отключить доступ по домену'}.`;
      if (repo!==release?.repo || mode==='apply') question+=`\nИсточник обновлений: ${repo}. При установке его код получит права root.`;
      if (mode==='apply') question+='\nНовые версии будут устанавливаться автоматически.';
      break;
    }
    case 'rci': body.token=f.rciToken; question='Проверить и сохранить новый токен RCI для управления DNS?'; break;
    case 'ndmc': question='Удалить токен RCI и перейти на управление DNS через ndmc?'; break;
    case 'disable': question='Отключить Telegram-бота и остановить уведомления?'; break;
    case 'pair': question='Отвязать текущий чат Telegram и создать новое приглашение?'; break;
    case 'bot':
      body.token=f.token;
      question=f.token ? (owner.configured ? 'Заменить токен Telegram и отвязать текущий чат?' : 'Подключить Telegram-бота и создать приглашение?') : 'Включить Telegram-бота с сохранённым токеном?';
      break;
    default: return null;
  }
  return confirm(question) ? body : null;
}
document.addEventListener('submit',async e=>{
  if(e.target.id!=='ownerForm')return;
  e.preventDefault();
  const op=e.submitter?.value;
  if(!op)return;
  const form=e.target, f=Object.fromEntries(new FormData(form)), out=form.querySelector('output');
  if(form.dataset.saving)return;
  if(op==='settings' && !panelRelease){out.textContent='Не удалось прочитать режим обновлений. Повторите поиск перед сохранением.';return;}
  if((op==='rci'||(op==='bot' && f.token)) && !window.isSecureContext){out.textContent='Для передачи нового токена откройте панель через HTTPS, например по защищённому адресу KeenDNS / CrazeDNS.';return;}
  const body=confirmedOwnerChange(op,f,ownerInfo,panelRelease);
  if(!body)return;
  form.dataset.saving='yes';
  form.elements.token.value='';form.elements.rciToken.value='';
  out.textContent='Сохранение…';
  try {
    const result=await api('owner-apply',body);
    if(result.invite){
      out.textContent='Откройте в личном чате в течение суток. Не пересылайте ссылку. ';
      const a=document.createElement('a');a.textContent='Привязать чат';a.href=result.invite;a.rel='noopener noreferrer';a.target='_blank';out.append(a);
      setTimeout(()=>a.remove(),300000);
    }else{
      showToast('Настройки сохранены.');await loadAudit();
    }
  } catch(err){out.textContent=err.message;}
  finally {delete form.dataset.saving;}
});
let backupRows=null, backupBusy=false, backupMessage='', backupPreview=null, backupsReadAt=0;
function previewText(report){
  if(!report.ok)return report.reason==='integrity'?'Проверка целостности не пройдена. Не используйте эту копию.':'Проверьте комплектность файлов, версию и доступность сохранённого LAN-адреса на br0.';
  const names={'registry.json':'карточки и опрос','sites.json':'сайты','release.conf':'обновления','availability.json':'наблюдение','mihomo-group':'группа Mihomo','telegram-port':'порт бота','start-crond':'автозапуск cron','managed-dns':'записи DNS',private:'частные настройки',telegram:'Telegram'};
  const lines=[`Проверка SHA-256 и LAN пройдена. Панель v${report.current} → v${report.version}.`];
  for(const [key,title] of [['add','Добавятся'],['replace','Будут заменены'],['remove','Будут удалены']]){
    const groups=report.changes.filter(x=>x.action===key).map(x=>names[x.group]||'настройки панели');
    if(groups.length)lines.push(`${title} · ${groups.join(', ')}.`);
  }
  if(!report.changes.length)lines.push('Изменений в файлах настроек не обнаружено.');
  lines.push('Задания панели в cron будут восстановлены. Другие задания сохранятся.');
  return lines.join('\n');
}
function backupPanel(){
  const rows=(backupRows||[]).map(({id,stamp:t,version,bytes})=>{
    const time=`${t.slice(6,8)}.${t.slice(4,6)}.${t.slice(0,4)} · ${t.slice(8,10)}:${t.slice(10,12)}:${t.slice(12)}`;
    const manual=id.startsWith('manual-');
    const report=backupPreview?.id===id?backupPreview:null;
    const button=(key,title)=>`<button class="mini-button" data-copy="${key}" data-copy-id="${esc(id)}" ${backupBusy?'disabled':''}>${title}</button>`;
    return `<div class="copy-row"><div><b>${esc(time)}</b><small>${manual?'Ручная':'Автоматическая'} · ${version?'v'+esc(version):'Версия не читается'} · ${(bytes/1048576).toFixed(2)} МБ</small></div><div class="site-tools">${button('check','Проверить')}${manual?'':button('keep','Сохранить как ручную')}${button('download','Скачать панель')}${location.protocol==='https:'||location.hostname==='localhost'?button('full','Скачать всё'):''}${button('restore','Восстановить')}${button('delete','Удалить')}</div>${report?`<div role="status" class="copy-report ${report.ok?'':'warn'}">${esc(previewText(report))}</div>`:''}</div>`;
  });
  const total=(backupRows||[]).reduce((sum,item)=>sum+item.bytes,0);
  return `<section class="panel" id="copies"><div class="panel-title"><div><h2>Копии KeeneticControl</h2><p>${backupRows?`${rows.length} шт. · ${(total/1048576).toFixed(2)} МБ · `:''}Время роутера. Хранятся три автоматические копии. Ручные удаляются отдельно.</p></div><div class="site-tools"><button class="primary-button" data-copy="create" ${backupBusy?'disabled':''}>Создать копию</button><button class="mini-button" data-copy="list" ${backupBusy?'disabled':''}>Обновить</button></div></div>
    <p>«Проверить» сверит файлы и покажет изменения при восстановлении. «Скачать панель» сохраняет приложение без настроек бота. Полный архив с секретами доступен через HTTPS или SSH-туннель на localhost.</p>
    <p role="status">${esc(backupMessage)}</p>${rows.slice(0,3).join('')||(backupRows?'Копий пока нет':'')}${rows.length>3?`<details ${backupRows.slice(3).some(b=>b.id===backupPreview?.id)?'open':''}><summary>Ещё ${rows.length-3}</summary>${rows.slice(3).join('')}</details>`:''}</section>`;
}
function drawCopies(){const block=$('#copies'); if(block) block.outerHTML=backupPanel();}
async function refreshBackups(op='list',id=''){
  if(backupBusy||panelInstalling||state.busy)return;
  if(op==='download'||op==='full'){
    if(op==='full'&&!confirm('В архив попадут токены, пароли и задания cron. Скачать в безопасное место?'))return;
    return exportBackup(id,op==='full');
  }
  if(op==='delete'&&!confirm('Удалить выбранную копию без возможности восстановления?'))return;
  if(op==='keep'&&!confirm('Сохранить копию как ручную? Она останется на диске до удаления.'))return;
  if(op==='restore'&&(fileState.loading||fileState.editor?.dirty))return showToast('Сначала завершите операции с файлами и сохраните изменения.',true);
  backupPreview=null;
  backupBusy=true; backupMessage=['check','restore'].includes(op)?'Проверка копии…':'Загрузка…'; drawCopies();
  try {
    if(op==='check'||op==='restore'){
      if(op==='restore')panelInstalling=true;
      const report=await api('backup-check',{id,confirmed:true});
      backupPreview={...report,id};backupMessage='';
      if(op==='check'||!report.ok)return;
      if(!confirm(previewText(report)+'\n\nСохранить текущее состояние и восстановить копию с перезапуском панели?'))return;
      backupMessage='Восстановление и проверка панели…';drawCopies();
      const before=(await api('release-status')).result?.at;
      await api('backup-restore-panel',{id,confirmed:true});
      const deadline=Date.now()+300000;let failures=0;
      while(Date.now()<deadline){
        await new Promise(resolve=>setTimeout(resolve,restartDelay(failures)));
        const status=await api('release-status').catch(()=>null);
        failures=status?0:failures+1;
        if(!status?.result||status.busy||status.result.at===before)continue;
        if(status.result.state==='installed'&&status.version===report.version){location.reload();return;}
        throw Error(lastOutcome(status)||(status.result.state==='rolledBack'?'Не удалось запустить копию. Предыдущее состояние восстановлено.':status.result.state==='recoveryFailed'?'Ошибка отката. Требуется проверка через SSH.':'Восстановление не выполнено. Проверьте копию и адрес LAN.'));
      }
      throw Error('Нет подтверждения восстановления. Проверьте доступ по локальному адресу.');
    }
    backupRows=await api('backup-'+op,{id,confirmed:true});
    backupsReadAt=Date.now();
    backupMessage=op==='create'?'Копия создана и проверена.':op==='delete'?'Копия удалена.':op==='keep'?'Копия сохранена как ручная.':'';
  }catch(err){backupMessage=err.message;}finally{backupBusy=false;if(op==='restore')panelInstalling=false;drawCopies();}
}
document.addEventListener('click',e=>{
  const button=e.target.closest('button[data-copy]');
  if(button) refreshBackups(button.dataset.copy,button.dataset.copyId);
});
// Portable profiles contain only explicitly selected, non-credential fields.
const profileStore='kc-profiles-v1';
let stagedProfile=null,profileBusy=false;
function portableProfile(input){
  const check=ok=>{if(!ok)throw Error('Некорректный профиль или неподдерживаемая версия файла.');};
  const token=v=>typeof v==='string'&&/^[a-zA-Z0-9._+-]{1,80}$/.test(v)&&!['constructor','prototype','__proto__'].includes(v);
  const known=(obj,key)=>typeof key==='string'&&Object.hasOwn(obj,key);
  const list=(a,max,validate)=>Array.isArray(a)&&a.length<=max&&a.every(validate)&&new Set(a).size===a.length;
  check(input?.format==='KeeneticControl'&&input.version===1);
  const d=input.dashboard;
  check(d&&known(themeNames,d.theme)&&['auto','single'].includes(d.layout)&&['mint','sky','lilac'].includes(d.tone)&&
    ['regular','compact'].includes(d.density)&&[0,20,60,120].includes(d.poll)&&rssOptions.includes(input.rss)&&
    (d.nic===''||token(d.nic))&&list(d.widgets,20,k=>known(widgetTitles,k))&&d.widgets.length&&
    list(d.links,3,k=>known(fastLinks,k)&&k!=='prefs')&&(d.services===null||list(d.services,256,token)));
  const dashboard={theme:d.theme,tone:d.tone,layout:d.layout,density:d.density,poll:d.poll,nic:d.nic,
    widgets:[...d.widgets],links:[...d.links],services:d.services&&[...d.services]};
  const r=input.registry;
  check(r&&known(profiles,r.profile)&&Array.isArray(r.items)&&r.items.length<=64);
  const items=r.items.map(i=>{
    check(i&&token(i.id)&&['auto','hidden','pinned'].includes(i.mode)&&['','http','https'].includes(i.scheme)&&
      ['','proxy','filtering','panels','scheduler','access','terminal','entware','other'].includes(i.group)&&
      (i.port===null||Number.isInteger(i.port)&&i.port>0&&i.port<=65535)&&
      (i.id.startsWith('custom-')?token(i.process):i.process===''));
    return {id:i.id,mode:i.mode,scheme:i.scheme,group:i.group,process:i.process,port:i.port};
  });
  check(new Set(items.map(i=>i.id)).size===items.length);
  check(input.sites===null||Array.isArray(input.sites)&&input.sites.length<=32);
  const sites=input.sites?.map(i=>{
    check(i&&typeof i.id==='string'&&/^[a-z0-9.-]{1,88}$/.test(i.id)&&
      (builtinSites.some(([id])=>id===i.id)||i.id.startsWith('web-')&&i.id.includes('.'))&&
      typeof i.quick==='boolean'&&['proxy','direct','both'].includes(i.route));
    return {id:i.id,quick:i.quick,route:i.route};
  })??null;
  check(!sites||new Set(sites.map(i=>i.id)).size===sites.length);
  return {format:'KeeneticControl',version:1,dashboard,rss:input.rss,registry:{profile:r.profile,items},sites};
}
function captureProfile(){
  const registry=state.data.registry||{profile:'standard',items:[]};
  return portableProfile({format:'KeeneticControl',version:1,dashboard:dashboardPrefs,rss:rssLimit,registry,sites:siteSettings?.sites??null});
}
function savedProfiles(){
  const slots=JSON.parse(localStorage.getItem(profileStore)||'[]');
  if(!Array.isArray(slots)||slots.length>6)throw Error('Не удалось прочитать профили.');
  return slots.map(slot=>({label:String(slot.label).slice(0,40),value:portableProfile(slot.value)}));
}
function downloadProfile(value,name){
  const payload=new Blob([JSON.stringify(value)],{type:'application/json'});
  if(payload.size>65536)throw Error('Размер профиля превышает 64 КБ.');
  const url=URL.createObjectURL(payload);
  const link=document.createElement('a');link.href=url;link.download=name;link.click();
  setTimeout(()=>URL.revokeObjectURL(url),2000);
}
function profilePlan(profile,data){
  const existing=data.registry?.items||[];
  const items=new Map(existing.map(i=>[i.id,i]));
  const lines=[];
  for(const item of profile.registry.items){
    const old=items.get(item.id);
    const custom=item.id.startsWith('custom-');
    const detected=custom?data.processes.some(p=>p.name===item.process):data.allServices.some(s=>s.id===item.id);
    const skip=!custom&&!detected;
    const label=custom?item.process:item.id;
    const modeName={pinned:'закреплено',hidden:'скрыто',auto:'авто'}[item.mode];
    lines.push(`${skip?'Пропуск':old?'Замена':'Добавление'} · ${label} · ${modeName}${item.port?' · '+(item.scheme||'TCP')+'/'+item.port:''}${custom&&!detected?' · процесс не найден':''}`);
    if(!skip)items.set(item.id,{...item,name:old?.name||item.process,detail:old?.detail||''});
  }
  return {items:[...items.values()],lines};
}
function profileView(){
  let slots=[],blocked=false;
  try{slots=savedProfiles();}catch{blocked=true;}
  const p=stagedProfile;
  const plan=p&&profilePlan(p,state.data);
  const button=(id,label,disabled=false)=>`<button class="mini-button" data-profile-action="${id}" ${disabled||profileBusy?'disabled':''}>${label}</button>`;
  return `<section class="panel profile-tools"><h2>Профили и перенос</h2>
    <p>Профиль включает оформление, порог RSS, режим опроса, правила карточек и список сайтов. В файле видны домены, интерфейс, порты и имена процессов. Пароли, Telegram, подписи карточек и адреса устройств исключены.</p>
    <div class="beta-actions">${button('export','Скачать профиль')}<label class="mini-button">Открыть JSON<input type="file" id="profileFile" accept=".json,application/json" ${profileBusy?'disabled':''}></label>
    ${button('save','Запомнить в браузере',blocked||slots.length>=6)}</div>
    ${blocked?'<p>Локальные профили недоступны. Можно работать с файлом.</p>':''}
    ${slots.map((slot,i)=>`<div class="profile-slot"><b>${esc(slot.label)}</b>${button('load-'+i,'Просмотреть')}${button('remove-'+i,'Удалить')}</div>`).join('')}
    ${p?`<section class="profile-plan"><h3>Предпросмотр · формат 1</h3>
      <p>Выберите нужные разделы по отдельности. Перед переносом на другой роутер сохраните текущий профиль и создайте резервную копию.</p>
      <h4>Этот браузер</h4><p>${themeNames[dashboardPrefs.theme]} → ${themeNames[p.dashboard.theme]} · виджетов ${p.dashboard.widgets.length} · RSS ${p.rss} МБ · интерфейс ${esc(p.dashboard.nic||'авто')}${p.dashboard.nic&&!Object.hasOwn(state.data.network.counters,p.dashboard.nic)?' (недоступен, будет выбран автоматически)':''}</p>
      <p>${p.dashboard.widgets.map(id=>esc(widgetTitles[id])).join(' · ')}</p>
      ${button('browser','Применить оформление и RSS')}
      <h4>Интеграции на роутере</h4><p>Режим ${esc(state.data.profile)} → ${p.registry.profile}. Остальные карточки сохраняются. Приложения не устанавливаются.</p>
      ${plan.lines.map(line=>`<p>${esc(line)}</p>`).join('')}
      ${button('apps','Применить режим и карточки',plan.items.length>64||!!state.data.registry?.invalid)}
      <h4>Маршруты сайтов</h4><p>${p.sites===null?'Список не загружен при экспорте.':'Замена списка · '+(siteSettings?.sites?.length??'—')+' → '+p.sites.length+'. Сначала проверьте маршруты в редакторе.'}</p>
      ${button('sites','Открыть в редакторе',p.sites===null)} ${button('cancel','Закрыть предпросмотр')}</section>`:''}
    <details><summary>Интеграции и диагностика</summary><p>Сводка JSON для внешних инструментов содержит только счётчики последнего снимка. Передачи во внешние сервисы нет.</p>
    ${button('summary','Скачать сводку JSON')} <button class="mini-button" data-registry>Реестр приложений</button></details>
  </section>`;
}
function redrawProfile(){
  const panel=$('[data-pane="profiles"]');
  if(panel)panel.innerHTML=profileView();
}
document.addEventListener('change',async e=>{
  if(e.target.id!=='profileFile'||profileBusy)return;
  const file=e.target.files[0];if(!file)return;
  stagedProfile=null;
  profileBusy=true;
  redrawProfile();
  try{
    if(file.size>65536)throw Error('Допустим файл до 64 КБ.');
    stagedProfile=portableProfile(JSON.parse(await file.text()));
  }catch{showToast('Не удалось прочитать профиль. Нужен JSON формата 1 до 64 КБ.',true);}
  finally{profileBusy=false;redrawProfile();}
});
document.addEventListener('click',async e=>{
  const action=e.target.closest('[data-profile-action]')?.dataset.profileAction;
  if(!action||profileBusy)return;
  const d=state.data,p=stagedProfile;
  try{
    if(action==='export')return downloadProfile(captureProfile(),'keenetic-control-profile.json');
    if(action==='summary')return downloadProfile({format:'KeeneticControl-summary',version:1,at:d.now,cpu:d.cpuPercent,ram:d.memory.usedPercent,
      tcp:d.ports.tcp,udp:d.ports.udp,services:d.services.length,down:d.services.filter(s=>s.status==='down').length,
      warnings:d.alerts.filter(a=>a.level==='warning').length,errors:d.alerts.filter(a=>a.level==='error').length},'keenetic-control-summary.json');
    if(action==='save'||/^(load|remove)-/.test(action)){
      const slots=savedProfiles(),i=Number(action.split('-')[1]);
      if(action==='save'){
        const label=prompt('Название профиля в этом браузере')?.trim().slice(0,40);
        if(!label||slots.length>=6)return;
        slots.push({label,value:captureProfile()});
      }else if(action.startsWith('load-')){stagedProfile=slots[i].value;redrawProfile();return;}
      else if(confirm('Удалить профиль «'+slots[i].label+'» из браузера?'))slots.splice(i,1);else return;
      localStorage.setItem(profileStore,JSON.stringify(slots));
    }else if(action==='cancel')stagedProfile=null;
    else if(action==='browser'&&p&&confirm('Заменить настройки обзора и порог RSS в этом браузере?')){
      const next={...p.dashboard};
      if(next.nic&&!Object.hasOwn(d.network.counters,next.nic))next.nic='';
      localStorage.setItem(prefsKey,JSON.stringify(next));dashboardPrefs=next;trendSamples.length=0;sampleTrends(d);
      restartRss(p.rss);showToast('Профиль браузера применён.');
    }else if(action==='sites'&&p?.sites){
      draftSites=p.sites.map(s=>({...s}));
      $('#sitesMessage').textContent='Предпросмотр. Список заменится только после сохранения.';
      $('#routeHelp').textContent=siteSettings?.mihomo?'Mihomo обнаружен.':'Mihomo не обнаружен. Проверьте маршруты «Только Mihomo».';
      drawSiteEditor();$('#siteDialog').showModal();return;
    }else if(action==='apps'&&p){
      const plan=profilePlan(p,d);
      if(plan.items.length>64||d.registry?.invalid)throw Error('Проверьте реестр и лимит 64 карточек.');
      if(!confirm('Сохранить общий режим опроса и показанные изменения реестра на роутере?'))return;
      profileBusy=true;redrawProfile();
      const saved=await api('registry-save',{revision:d.registry?.revision??0,items:plan.items,profile:p.registry.profile},'registry=1');
      state.data.registry=saved;resolveRegistry(state.data);state.data.alerts=buildAlerts(state.data);render();showToast('Реестр обновлён.');
    }
  }catch(err){showToast(err.message,true);}
  finally{profileBusy=false;redrawProfile();}
});
let maintenanceSection='copies';
function selectPane(key) {
  maintenanceSection=key;
  const pane=$('[data-pane="profiles"]');
  if(key==='profiles'&&pane)pane.innerHTML=profileView();
  $$('[data-pane]').forEach(p=>p.hidden=p.dataset.pane!==key);
  $$('.section-switch [data-section]').forEach(b=>b.setAttribute('aria-pressed',String(b.dataset.section===key)));
}
document.addEventListener('click',e=>{
  const button=e.target.closest('[data-section]');
  if(button) selectPane(button.dataset.section);
  if(button?.hasAttribute('data-open-owner')){
    const owner=$('[data-disclosure-key="owner"]');
    if(owner) owner.open=true;
  }
});
function maintenanceView() {
  const audit = state.audit || [];
  const sections=[['copies','Копии'],['owner','Настройки'],['bot','Telegram'],['profiles','Профили'],['audit','Действия']];
  return `<nav class="section-switch" aria-label="Обслуживание">${sections.map(([key,title])=>`<button data-section="${key}" aria-pressed="${maintenanceSection===key}">${title}</button>`).join('')}</nav>
  <div data-pane="profiles"></div><div data-pane="owner">${ownerCard()}</div><div data-pane="bot">${telegramCard()||`<section class="panel"><div class="panel-title"><div><h2>Telegram</h2><p>${telegramStatus?'Бот отключён. Включите его или добавьте токен в настройках владельца.':'Статус бота пока недоступен.'}</p></div><button class="secondary-button" data-section="owner" data-open-owner>Настроить бота</button></div></section>`}</div><div data-pane="copies">${backupPanel()}<section class="panel"><div class="panel-title"><div><h2>Экспорт сведений о системе</h2><p>Загрузите сведения о версиях и пакетах в архив.</p></div></div><div class="backup-actions"><label class="backup-option"><input id="backupConfigs" type="checkbox"><span><b>Добавить выбранные конфигурации</b><small>Включает feeds Entware, настройки Z2R/Zapret2 и YAML/CONF файлы XKeen/Mihomo. Они могут содержать ключи доступа.</small></span></label><button class="primary-button" data-backup-export ${state.busy ? 'disabled' : ''}>Скачать архив</button></div><p class="update-hint">Архив формируется во временной папке и удаляется с роутера сразу после скачивания. Логи и секреты панели в него не включаются.</p></section></div><div data-pane="audit"><div class="section-head"><div><h2>Действия панели</h2><p>Недавние команды обслуживания, без вывода команд и секретов.</p></div><button class="secondary-button" data-audit-refresh>Обновить список</button></div><details class="data-disclosure" data-disclosure-key="audit"><summary><span>Показать историю действий · ${audit.length}</span><span class="disclosure-action">Развернуть</span></summary><div class="disclosure-body"><div class="table-wrap"><table class="data-table"><thead><tr><th>Время</th><th>Действие</th><th>Объект</th><th>Результат</th></tr></thead><tbody>${audit.map((item) => `<tr><td class="mono">${esc(item.time)}</td><td>${esc(item.action)}</td><td>${esc(item.target)}</td><td>${item.result === 'ok' ? '<span class="status-pill">Выполнено</span>' : '<span class="status-pill down">Ошибка</span>'}</td></tr>`).join('') || '<tr><td class="table-empty" colspan="4">Действий пока нет.</td></tr>'}</tbody></table></div></div></details><p class="port-note">История хранится только во временном каталоге роутера, ограничена последними 200 действиями и сбрасывается после перезагрузки.</p></div>`;
}
function render(headerOnly = false) {
  updateHeader();
  const content = $('#viewContent'); const error = $('#connectionError');
  error.hidden = !state.error;
  error.innerHTML = state.error ? `<b>Не удалось получить данные с роутера</b>${esc(state.error)}<br><span>${state.data ? 'На экране данные последнего успешного опроса.' : 'Проверьте доступ к панели и повторите обновление.'}</span>` : '';
  if (headerOnly && state.data) return;
  $$('details[data-disclosure-key]', content).forEach((item) => { state.disclosures[item.dataset.disclosureKey] = item.open; });
  if (!state.data) { content.innerHTML = state.error ? '' : '<div class="metric-grid"><div class="skeleton"></div><div class="skeleton"></div><div class="skeleton"></div><div class="skeleton"></div></div>'; return; }
  const active = document.activeElement;
  const restore = content.contains(active) && active.id;
  const selection = restore && (active.tagName === 'INPUT' || active.tagName === 'TEXTAREA')
    ? [active.selectionStart, active.selectionEnd, active.selectionDirection] : null;
  const editorScroll = active.id === 'fileEditor' ? active.scrollTop : null;
  content.innerHTML = state.view === 'overview' ? overview(state.data) : state.view === 'apps' ? appsView(state.data) : state.view === 'ports' ? portsView(state.data) : state.view === 'network' ? networkView() : state.view === 'history' ? historyView(state.data) : state.view === 'files' ? filesView() : state.view === 'maintenance' ? maintenanceView() : state.view === 'packages' ? packagesView(state.data) : logsView(state.data);
  if(state.view==='maintenance') selectPane(maintenanceSection);
  $$('details.data-disclosure', content).forEach((item) => {
    const action = $('.disclosure-action', item);
    if (action) action.textContent = item.open ? 'Свернуть' : 'Развернуть';
  });
  const replacement = restore && document.getElementById(restore);
  if (replacement) {
    replacement.focus({ preventScroll: true });
    if (selection?.[0] != null) replacement.setSelectionRange(...selection);
    if (editorScroll !== null) replacement.scrollTop = editorScroll;
  }
}
document.addEventListener('toggle', (event) => {
  const item = event.target;
  if(item instanceof HTMLDetailsElement && item.hasAttribute('data-event-group') && item.isConnected){
    item.querySelector('.event-body').innerHTML=item.open?issueDetail(Number(item.dataset.eventGroup)):'';
    return;
  }
  if (!(item instanceof HTMLDetailsElement) || !item.dataset.disclosureKey) return;
  if(!item.isConnected)return;
  state.disclosures[item.dataset.disclosureKey] = item.open;
  if(item.dataset.disclosureKey==='processes'&&item.open&&!$('#processRows').childElementCount)refreshProcessResults();
  const action = $('.disclosure-action', item);
  if (action) action.textContent = item.open ? 'Свернуть' : 'Развернуть';
}, true);
function navigate(view, serviceId = '') {
  if (!Object.hasOwn(views,view) || (view === state.view && !serviceId)) return;
  if (state.view === 'files' && fileState.loading && view !== 'files') return showToast('Дождитесь завершения операции с файлами.', true);
  if (state.view === 'files' && view !== 'files' && !canLeaveEditor()) return;
  if (state.view === 'files' && view !== 'files') fileState.editor = null;
  activeAnalysis=null; logMode='rows'; state.logTopic='all'; state.view = view; state.selectedService = serviceId; state.search = ''; state.processPage = 1; render(); window.scrollTo({ top: 0, behavior: 'smooth' });
  if (view === 'packages') {
    loadCatalog(state.catalogQuery);
    if(!panelRelease || Date.now()-lastPanelRead>60000) loadPanelRelease();
  }
  if (view === 'apps') { loadWebHealth(); loadCron(); loadAvailability(true,true); }
  if (view === 'network') { loadNetworkInfo(); loadAvailability(false,true); refreshDnsBenchmark(); loadDnsSettings(); }
  if (view === 'history') loadHistory();
  if (view === 'maintenance') loadAudit(true);
  if (view === 'files') { loadFiles(true); loadStorageHealth(); }
}
async function fetchWithTimeout(url, options, timeoutMs, consume) {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const response = await fetch(url, { ...options, signal: controller.signal });
    return await consume(response);
  } catch (error) {
    if (error?.name === 'AbortError') throw new Error('Время ожидания ответа роутера истекло.');
    throw error;
  } finally { clearTimeout(timeout); }
}
const pendingReads=new Map();
function api(action,body=null,query=''){
  if(body!==null||query.includes('refresh=1')||query.includes('fresh=1'))return requestApi(action,body,query);
  const key=action+'?'+query;
  if(!pendingReads.has(key))pendingReads.set(key,requestApi(action,body,query).finally(()=>pendingReads.delete(key)));
  return pendingReads.get(key);
}
async function requestApi(action, body = null, query = '') {
  const timeoutMs = longApiActions.has(action) ? 300000 : 30000;
  const url = body === null
    ? `/cgi-bin/api.sh?action=${encodeURIComponent(action)}${query}&_=${Date.now()}`
    : `/cgi-bin/api.sh${query ? `?${query.replace(/^&/, '')}` : ''}`;
  const options = body === null ? { cache: 'no-store' } : {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ action, ...body }), cache: 'no-store',
  };
  return fetchWithTimeout(url, options, timeoutMs, async (response) => {
    const payload = await response.json();
    if (!response.ok || payload.ok === false) throw new Error(payload.error || payload.output?.trim().split(/\r?\n/).at(-1) || `HTTP ${response.status}`);
    return payload;
  });
}
async function loadWebHealth() {
  try { state.webHealth = await api('web-health'); if (state.view === 'apps') render(); }
  catch (error) { showToast(`Проверка панелей: ${error.message}`, true); }
}
async function loadNetworkInfo() {
  try { state.networkInfo = await api('network');
    state.networkInfo.readAt=state.data?.now;
    for (const p of state.networkInfo.probes||[]) acceptPair(p);
    const endpoints=new Set((state.networkInfo.dns?.servers||[]).map(s=>`${s.address}#${s.port}`));
    for(const key of accessTests.dns.keys())if(!endpoints.has(key))accessTests.dns.delete(key);
    if (state.view === 'network') render(); }
  catch (error) { state.networkInfo = { clients: [], routes: [] }; if (state.view === 'network') render(); showToast(error.message, true); }
}
async function loadHistory() {
  if (historyLoading) return;
  historyLoading = true;
  lastHistoryReadAt = Date.now();
  try {
    historyStatus = await api('history-status');
    state.history = await api('metrics-history');
    const newest = state.history.at(-1)?.time || 0;
    lastHistorySampleAt = Math.max(lastHistorySampleAt, newest * 1000);
    if (state.view === 'history') render();
    await recordHistorySample();
  } catch (error) { showToast(`История метрик: ${error.message}`, true); }
  finally { historyLoading = false; }
}
async function setHistoryMode(enabled) {
  if (!window.confirm(enabled ? 'Включить фоновый сбор каждые 5 минут с хранением до 7 дней на USB?' : 'Выключить фоновый сбор? Сохранённые данные останутся на USB.')) return;
  try { await api('history-config', { enabled }); await loadHistory(); showToast(enabled ? 'Фоновый сбор включён.' : 'Фоновый сбор выключен.'); }
  catch (error) { showToast(`История: ${error.message}`, true); }
}
let telegramStatus = null;
let telegramDraft=null;
function botOptions(form){
  const data=new FormData(form);
  return {sites:accessServices.map(([id])=>id).filter(id=>data.has(id)),fast:data.has('fast'),
    alerts:data.has('alerts'),updates:data.has('updates'),notes:data.has('notes'),
    dnsReport:data.get('dnsReport'),alertScope:data.get('alertScope'),
    ...Object.fromEntries(['quietFrom','quietTo','dnsHour','digestHour'].map(id=>[id,Number(data.get(id))]))};
}
function botTime(value,minute='00'){return String(value).padStart(2,'0')+':'+minute;}
function botSchedule(s){
  const lines=[];
  if(s.digestHour>=0)lines.push('Общий отчёт в '+botTime(s.digestHour,'11'));
  if(s.dnsReport==='hourly')lines.push('DNS каждый час');
  else if(s.dnsReport!=='off')lines.push('DNS в '+botTime(s.dnsHour??9,'11'));
  if(s.quietFrom!==s.quietTo)lines.push('Без звука с '+botTime(s.quietFrom)+' до '+botTime(s.quietTo));
  return lines.join(' · ')||'Плановые сводки отключены';
}
function telegramCard() {
  const b=telegramStatus;
  if(!b||b.mode==='off')return '';
  const s={quietFrom:0,quietTo:0,dnsHour:9,digestHour:-1,alertScope:'all',dnsReport:'daily',sites:[],...b.settings,...telegramDraft};
  const label={linked:'Чат подключён',waiting:'Ожидает код',unpaired:'Нужна привязка'}[b.mode]||'Проверьте привязку';
  const mode=b.problem?'Ошибка связи с Telegram':b.listening?'Быстрый ответ активен':b.settings.fast?'Ожидание подключения':'Опрос раз в 2 минуты';
  const flag=(id,name,on)=>`<label><input type="checkbox" name="${id}" ${on?'checked':''}> ${name}</label>`;
  const select=(key,label,options)=>`<label>${label}<select name="${key}" class="select-control">${options.map(([value,name])=>`<option value="${value}" ${s[key]===value?'selected':''}>${name}</option>`).join('')}</select></label>`;
  const hours=Array.from({length:24},(_,i)=>[i,botTime(i)]);
  const slots=hours.map(([i])=>[i,botTime(i,'11')]);
  const advice=[];
  if(!b.scheduled)advice.push('Проверьте cron в службах. Часовые отчёты не запланированы.');
  if(b.mode!=='linked')advice.push('Завершите привязку личного чата в настройках владельца.');
  if(b.problem)advice.push('Нет связи с Telegram. Проверьте DNS и доступ к API бота.');
  if(b.queued>0)advice.push('Есть сообщения в очереди. Проверьте статус после следующей попытки доставки.');
  if(b.report?.at&&Date.now()/1000-b.report.at>7500)advice.push('Последнему отчёту больше двух часов.');
  const commands=[['Статус','/status','Полный отчёт. При нехватке свежих данных возможны проверки.'],['Службы','/services','Состояние и сбои'],['Сайты','/sites','Последний отчёт по маршрутам'],['DNS','/dns','Резолвер и статистика System'],['Обновления','/updates','Версии и новые релизы'],['Инциденты','/events','Последние 10 событий служб'],['Сеть','/network','Последние ping, DNS и DHCP'],['VPN','/vpn','Проверка OpenConnect'],['Проблемы','/issues','Сбои и перепроверки служб'],['Помощь','/help','Список команд']];
  return `<section class="panel bot-card"><div class="panel-title"><div><h2>Telegram · ${label}</h2><p>${mode} · ${b.scheduled?'Проверка каждый час':'Расписание неактивно'}</p></div><button class="mini-button" data-audit-refresh>Обновить статус</button></div>
    <div class="bot-overview"><div><small>Последняя проверка</small><b>${checkedTime(b.report?.at)}</b></div><div><small>Очередь сообщений</small><b>${Number(b.queued)||0}</b></div><div><small>Сайты в отчёте</small><b id="botCount">${accessServices.filter(([id])=>s.sites.includes(id)).length} / ${accessServices.length}</b></div></div>
    ${advice.length?`<div class="bot-advice">${advice.map(t=>`<p>${t}</p>`).join('')}</div>`:''}
    ${b.report?.errors?`<p class="warn">Нет данных · ${esc(b.report.errors)}</p>`:''}
    <details class="bot-commands" data-disclosure-key="bot-commands" ${state.disclosures['bot-commands']?'open':''}><summary>Кнопки и команды бота</summary>
      <p class="port-note">Отправьте /help в привязанный личный чат, чтобы получить новую клавиатуру. Команды доступны только для чтения.</p>
      ${commands.map(([name,cmd,hint])=>`<div><b>${name}</b><code>${cmd}</code><span>${hint}</span></div>`).join('')}</details>
    <form id="telegramOptions">
      <fieldset><legend>Уведомления</legend>
      ${flag('fast','Быстрый ответ на команды',s.fast)}
      ${flag('alerts','Сбои и восстановление',s.alerts)}
      ${flag('updates','Новые версии ПО и конфигов',s.updates)}
      ${flag('notes','Описания обновлений',s.notes)}
      ${select('alertScope','Сообщать о сбоях',[['all','Службы, ping и сайты'],['services','Службы и ping'],['sites','Только сайты']])}</fieldset>
      <p class="port-note">При включённой проверке связи в службах бот сообщает о двух пропусках ping подряд и восстановлении. Проверки вручную не меняют состояние уведомлений.</p>
      <fieldset><legend>Расписание · время роутера</legend>
      ${select('digestHour','Ежедневный отчёт',[[-1,'Выключен'],...slots])}
      ${select('dnsReport','Сводка DNS',[['daily','Раз в день'],['hourly','Каждый час'],['off','Только по команде']])}
      ${select('dnsHour','Время сводки DNS',slots)}
      ${select('quietFrom','Без звука с',hours)}
      ${select('quietTo','До',hours)}
      <p class="port-note">Одинаковое время отключает тихий режим. В тихие часы сообщения приходят сразу, без звука. Совпадающие сводки объединяются.</p>
      <output id="botSchedule">${esc(botSchedule(s))}</output></fieldset>
      <details class="bot-commands" data-disclosure-key="bot-sites" ${state.disclosures['bot-sites']?'open':''}><summary>Сайты для отчёта и ежечасной проверки</summary>
      <div class="site-tools"><button type="button" class="mini-button" data-bot-pick="all">Выбрать все</button><button type="button" class="mini-button" data-bot-pick="quick">Как на обзоре</button><button type="button" class="mini-button" data-bot-pick="none">Снять выбор</button></div>
      <fieldset id="botSites">${accessServices.map(([id,name])=>flag(id,esc(name),s.sites.includes(id))).join('')}</fieldset></details>
      <p class="port-note">Быстрый режим использует исходящее соединение Telegram. Без него команды проверяются раз в две минуты. Маршруты сайтов задаются в разделе «Сеть».</p>
      <div class="update-actions"><button type="submit" class="primary-button">Сохранить настройки</button><button type="button" class="mini-button" id="botReset" ${telegramDraft?'':'hidden'}>Отменить изменения</button></div>
    </form></section>`;
}
function updateBotDraft(form){
  telegramDraft=botOptions(form);
  $('#botSchedule').textContent=botSchedule(telegramDraft);
  $('#botCount').textContent=telegramDraft.sites.length+' / '+accessServices.length;
  $('#botReset').hidden=false;
}
document.addEventListener('change',e=>{
  if(e.target.form?.id==='telegramOptions')updateBotDraft(e.target.form);
});
document.addEventListener('click',e=>{
  if(e.target.id==='botReset'){telegramDraft=null;render();return;}
  const btn=e.target.closest('[data-bot-pick]');if(!btn)return;
  const mode=btn.dataset.botPick;
  for(const input of $$('#botSites input'))input.checked=mode==='all'||mode==='quick'&&quickIds.includes(input.name);
  updateBotDraft(btn.form);
});
document.addEventListener('submit',async e=>{
  if(e.target.id!=='telegramOptions')return;
  e.preventDefault();
  const data=botOptions(e.target);
  const button=e.target.querySelector('button[type=submit]');
  button.disabled=true;
  try {
    await api('telegram-settings',data);
    telegramDraft=null;
    showToast('Настройки Telegram сохранены.');
    await loadAudit();
  } catch(err){showToast(err.message,true);}
  finally{button.disabled=false;}
});
async function loadAudit(reuse=false) {
  if(!backupBusy&&(!backupRows||Date.now()-backupsReadAt>60000))refreshBackups();
  const release=reuse && panelRelease && Date.now()-lastPanelRead<60000 ? null : loadPanelRelease();
  [telegramStatus,ownerInfo] = await Promise.all(['telegram-status','owner-info'].map(key=>api(key).catch(()=>null)));
  await release;
  if (!panelInstalling) drawPanelRelease();
  try { state.audit = await api('audit-log'); if (state.view === 'maintenance') render(); }
  catch (error) { showToast(`Журнал действий: ${error.message}`, true); }
}
let snapshotInFlight = null;
async function fetchSnapshot(force = false) {
  if (snapshotInFlight) {
    const pending = snapshotInFlight;
    await pending;
    if (!force) return;
  }
  if (panelInstalling || (!force && (state.busy || state.refreshing))) return;
  $('#refreshButton').classList.add('busy');
  const request = (async () => {
    try {
      const raw = await api('snapshot', null, force ? '&fresh=1' : '');
      if(!Number.isFinite(raw?.now)||!raw.connected||typeof raw.model!=='string'||
        !['logs','packages','services','upgrades','processes','listeners','indices','feeds'].every(key=>Array.isArray(raw[key]))){
        throw Error('Получены неполные данные. Повторите обновление.');
      }
      const unchanged = state.data?.now === raw.now && !force && state.data?.registry?.revision===raw.registry?.revision;
      const headerOnly = state.data && (unchanged || ['files', 'maintenance', 'network', 'history'].includes(state.view));
      const recovered=Boolean(state.error);
      if (!unchanged) state.data = normalize(raw);
      lastBackgroundRead=Date.now();
      state.error = '';
      render(headerOnly && !(recovered && unchanged && state.view==='overview'));
      if(document.hidden||!effectivePoll())return;
      const profile=profiles[state.data.profile];
      if(onVersionPage())loadVersions();
      if (state.view === 'overview' && dashboardPrefs.widgets.includes('sites') && !document.hidden && !accessTests.running && Date.now() >= nextQuick) {
        nextQuick = Date.now() + profile.quick*3600000;
        runAccessTests('quick');
      }
      if (onVersionPage() && detected("zator") && Date.now() >= nextZ2r) loadZ2r();
      if(onVersionPage()&&detected("xkeen")) maybeCheckXkeen();
      if(onVersionPage()&&detected("zator")) maybeCheckZator();
      if (state.view === 'history' && historyStatus.enabled && Date.now() - lastHistoryReadAt >= 300000) loadHistory();
      else if (!historyLoading) recordHistorySample();
    } catch (error) { state.error = error.message || 'Ошибка связи с роутером'; render(Boolean(state.data)); }
    finally { $('#refreshButton').classList.remove('busy'); }
  })();
  snapshotInFlight = request;
  try { await request; } finally { if (snapshotInFlight === request) snapshotInFlight = null; }
}
let catalogSearchTimer = null;
async function loadCatalog(query = state.catalogQuery, category = state.catalogCategory, page = 1) {
  clearTimeout(catalogSearchTimer);
  const request = ++state.catalogRequest;
  state.catalogQuery = query;
  state.catalogCategory = category;
  state.catalogBusy = true; state.catalogError = '';
  refreshCatalogResults();
  try {
    const result = await api('package-catalog', { query, category, page });
    if (request !== state.catalogRequest) return;
    state.catalog = result;
  } catch (error) {
    if (request !== state.catalogRequest) return;
    state.catalogError = error.message || 'Не удалось загрузить каталог Entware.';
  } finally {
    if (request === state.catalogRequest) { state.catalogBusy = false; refreshCatalogResults(); }
  }
}
function scheduleCatalogSearch(query) {
  state.catalogQuery = query;
  state.catalogRequest++;
  clearTimeout(catalogSearchTimer);
  if (query.trim().length === 1) {
    state.catalogBusy = false; state.catalogError = '';
    refreshCatalogResults();
    return;
  }
  state.catalogBusy = true; state.catalogError = '';
  refreshCatalogResults();
  catalogSearchTimer = setTimeout(() => loadCatalog(query), 500);
}
async function maybeCheckXkeen() {
  if (!state.data || state.busy || state.refreshing || document.hidden) return;
  const checkedAt = state.data.xkeenUpdate?.checkedAt || 0;
  const lastAttempt = Number(localStorage.getItem('keenetic-xkeen-check-at') || 0);
  const now = Date.now();
  if (now - checkedAt * 1000 < profiles[state.data.profile].versions * 3600 * 1000 || now - lastAttempt < profiles[state.data.profile].versions * 3600 * 1000) return;
  localStorage.setItem('keenetic-xkeen-check-at', String(now));
  await checkXkeen(true);
}
async function maybeCheckZator() {
  if (!state.data || state.busy || state.refreshing || document.hidden) return;
  const checkedAt = state.data.zatorUpdate?.checkedAt || 0;
  const lastAttempt = Number(localStorage.getItem('keenetic-zator-check-at') || 0);
  const now = Date.now();
  if (now - checkedAt * 1000 < profiles[state.data.profile].versions * 3600 * 1000 || now - lastAttempt < profiles[state.data.profile].versions * 3600 * 1000) return;
  localStorage.setItem('keenetic-zator-check-at', String(now));
  await checkZator(true);
}
async function checkZator(silent = false) {
  if (state.busy) return;
  state.busy = true; render(silent && ['network', 'history', 'maintenance', 'files'].includes(state.view));
  try {
    state.data.zatorUpdate = await api('zator-check', null, '&refresh=1');
    if (!silent) showToast(state.data.zatorUpdate.available || state.data.zatorUpdate.webAvailable ? `Для Zator доступно обновление ${state.data.zatorUpdate.latest}` : `Zator актуален · ${state.data.zatorUpdate.installed}`);
  } catch (error) {
    state.data.zatorUpdate = { ...(state.data.zatorUpdate || {}), error: error.message };
    if (!silent) showToast(error.message, true);
  } finally { state.busy = false; render(silent && ['network', 'history', 'maintenance', 'files'].includes(state.view)); }
}
async function recordHistorySample() {
  if (historyStatus.enabled) return;
  if (state.view !== 'history' || document.hidden || !state.data || state.data.cpuPercent == null) return;
  const now = Date.now();
  if (now - lastHistorySampleAt < 60000) return;
  lastHistorySampleAt = now;
  const traffic = state.data.network.rates.br0 || { rxBps: 0, txBps: 0 };
  try {
    await api('metrics-sample', { cpu: state.data.cpuPercent, memory: state.data.memory.usedPercent, availableMb: state.data.memory.availableMb, swapUsedMb: state.data.memory.swapUsedMb, temperature: state.data.temperatureC, rx: traffic.rxBps, tx: traffic.txBps });
    state.history = await api('metrics-history');
    const newest = state.history.at(-1)?.time || 0;
    lastHistorySampleAt = Math.max(lastHistorySampleAt, newest * 1000);
    if (state.view === 'history') render();
  } catch { lastHistorySampleAt = 0; }
}
async function checkXkeen(silent = false) {
  if (state.busy) return;
  state.busy = true; render(silent && ['network', 'history', 'maintenance', 'files'].includes(state.view));
  try {
    const result = await api('xkeen-check');
    state.data.xkeenUpdate = result; state.data.alerts = buildAlerts(state.data);
    if (!silent) showToast(result.available ? `Доступен XKeen ${result.latest}` : `XKeen актуален · ${result.installed}`);
  } catch (error) {
    state.data.xkeenUpdate = { ...(state.data.xkeenUpdate || {}), error: error.message };
    if (!silent) showToast(error.message, true);
  } finally { state.busy = false; render(silent && ['network', 'history', 'maintenance', 'files'].includes(state.view)); }
}
async function refreshOpkg() {
  if (state.refreshing || state.busy) return;
  state.refreshing = true; render();
  try {
    const result = await api('opkg-update', {});
    showToast(result.catalogOk ? 'Списки opkg и каталог Entware обновлены.' : 'Списки opkg обновлены. Каталог будет пересобран при следующем поиске.');
  } catch (error) { showToast(error.message, true); }
  finally {
    await fetchSnapshot(true);
    if (state.view === 'packages') await loadCatalog(state.catalogQuery);
    state.refreshing = false; render();
  }
}
async function runService(service, operation) {
  const labels = { start: 'запустить', stop: 'остановить', restart: 'перезапустить', enable: 'включить автозапуск', disable: 'отключить автозапуск' };
  let warnings = '';
  if ((['xkeen', 'zapret2'].includes(service) || service.startsWith('entware-')) && ['stop', 'restart'].includes(operation)) warnings = '\n\nЭта служба может предоставлять сетевой сервис; соединения могут временно прерваться.';
  if (service === 'ssh' && ['stop', 'restart'].includes(operation)) warnings = '\n\nЭто остановит или перезапустит SSH Entware. Панель продолжит работать по HTTP.';
  if (service === 'cron' && ['stop', 'restart'].includes(operation)) warnings = '\n\nПока cron остановлен, плановые задачи XKeen и Z2R выполняться не будут.';
  if (['enable', 'disable'].includes(operation)) warnings = '\n\nИзменится запуск при следующей загрузке. Текущее состояние процесса не изменится.';
  if (!window.confirm(`Подтвердить: ${labels[operation]} службу «${service}»?${warnings}`)) return;
  if (state.busy) return;
  state.busy = true; render();
  try {
    const result = await api('service', { service, operation });
    await fetchSnapshot(true);
    showToast(result.ok ? `Команда «${labels[operation]}» отправлена для ${service}.` : `Команда завершилась с кодом ошибки: ${service}.`, !result.ok);
  } catch (error) { showToast(error.message, true); }
  finally { state.busy = false; render(); }
}
async function updateXkeen() {
  const x = state.data?.xkeenUpdate;
  if (!x?.available) return;
  if (!window.confirm(`Обновить XKeen с ${x.installed} до ${x.latest}? Штатный updater создаст резервную копию и может перезапустить прокси.`)) return;
  state.busy = true; render();
  try {
    const result = await api('xkeen-update', {});
    await fetchSnapshot(true);
    showToast(result.ok ? `XKeen обновлён: ${result.update?.installed || x.latest}` : 'Updater XKeen завершился с ошибкой.', !result.ok);
  } catch (error) { showToast(error.message, true); }
  finally { state.busy = false; render(); }
}
async function updatePackage(name, version) {
  if (!window.confirm(`Установить обновление ${name} до версии ${version}? Это изменит файлы Entware и может перезапустить связанные службы.`)) return;
  if (state.busy) return;
  state.busy = true; render();
  try {
    const result = await api('package-upgrade', { package: name });
    await fetchSnapshot(true);
    if (state.view === 'packages') await loadCatalog(state.catalogQuery);
    showToast(result.ok ? `Пакет ${name} обновлён.` : `Не удалось обновить пакет ${name}.`, !result.ok);
  } catch (error) { showToast(error.message, true); }
  finally { state.busy = false; render(); }
}
async function installPackage(name, version, feed) {
  if (state.busy) return;
  const accepted = window.confirm(`Установить ${name}? Версия в каталоге: ${version} (${feed}). opkg выберет пакет из настроенных источников и может добавить зависимости или запустить службу.`);
  if (!accepted) return;
  state.busy = true; render();
  try {
    const result = await api('package-install', { package: name });
    await fetchSnapshot(true);
    if (state.view === 'packages') await loadCatalog(state.catalogQuery);
    showToast(result.ok ? `Пакет ${name} установлен. Список служб обновлён.` : `Не удалось установить пакет ${name}.`, !result.ok);
  } catch (error) { showToast(error.message, true); }
  finally { state.busy = false; render(); }
}
async function removePackage(name) {
  if (state.busy || packageProtected(name)) return;
  let preview;
  try { preview = await api('package-dependents', { package: name }); }
  catch (error) { showToast(`Пакет не удалён: ${error.message}`, true); return; }
  const dependents = preview.dependents || [];
  if (dependents.length) {
    window.alert(`Нельзя удалить ${name}. От него зависят: ${dependents.join(', ')}`);
    return;
  }
  if (!window.confirm(`Удалить пакет ${name}? Зависимых установленных пакетов не найдено. opkg повторно проверит зависимости перед удалением.`)) return;
  state.busy = true; render();
  try {
    const result = await api('package-remove', { package: name });
    await fetchSnapshot(true);
    if (state.view === 'packages') await loadCatalog(state.catalogQuery);
    showToast(result.ok ? `Пакет ${name} удалён.` : `Не удалось удалить пакет ${name}.`, !result.ok);
  } catch (error) { showToast(error.message, true); }
  finally { state.busy = false; render(); }
}
async function exportBackup(savedId="",full=false) {
  if (state.busy) return;
  const includeConfigs = !savedId && $('#backupConfigs')?.checked === true;
  if (includeConfigs && !window.confirm('В выбранных конфигурациях могут быть пароли, токены и ключи. Сохранить архив в безопасное место?')) return;
  state.busy = true; render();
  try {
    const { blob, filename } = await fetchWithTimeout('/cgi-bin/api.sh', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(savedId?{action:'backup-export-panel',id:savedId,confirmed:true,full}:{ action: 'backup-export', includeConfigs }), cache: 'no-store',
    }, 300000, async (response) => {
      if (!response.ok) {
        const payload = await response.json().catch(() => ({}));
        throw new Error(payload.error || `HTTP ${response.status}`);
      }
      return { blob: await response.blob(), filename: response.headers.get('Content-Disposition')?.match(/filename="([^"]+)"/)?.[1] };
    });
    const url = URL.createObjectURL(blob);
    const anchor = document.createElement('a');
    anchor.href = url;
    anchor.download = filename || 'keenetic-monitor-backup.tar.gz';
    anchor.click();
    URL.revokeObjectURL(url);
    showToast('Архив скачан. Временная копия удалена с роутера.');
    await api('audit-log').then((items) => { state.audit = items; });
  } catch (error) { showToast(`Экспорт: ${error.message}`, true); }
  finally { state.busy = false; render(); }
}

document.addEventListener('click', (event) => {
  const serviceJump = event.target.closest('[data-service-jump]');
  if(serviceJump)return jumpToService(serviceJump.dataset.serviceJump);
  const target=event.target.closest('[data-scroll]');
  if(target) {
    document.getElementById(target.dataset.scroll)?.scrollIntoView({block:'start'});
    return;
  }
  if(event.target.closest('[data-rss-reset]')){
    if(confirm('Начать наблюдение за памятью процессов заново в этой вкладке?'))restartRss();
    return;
  }
  const rssTarget=event.target.closest('[data-rss-pid]');
  if(rssTarget){
    state.search=$('#processSearch').value='#'+rssTarget.dataset.rssPid;
    state.processPage=1;
    refreshProcessResults();
    $('[data-disclosure-key="processes"]').open=true;
    $('#processSearch').focus({preventScroll:true});
    $('#processSearch').scrollIntoView({block:'center'});
    return;
  }
  const renameDevice=event.target.closest('[data-device-name]');
  if(renameDevice){
    try{
      const key=deviceStorageKey()+':labels',id=renameDevice.dataset.deviceName;
      const names=new Map(Object.entries(JSON.parse(localStorage.getItem(key)||'{}')));
      const label=prompt('Имя устройства в этом браузере. Оставьте пустым для удаления.',names.get(id)||'');
      if(label===null)return;
      if(label.trim())names.set(id,label.trim().slice(0,48));else names.delete(id);
      if(names.size>1024)throw Error();
      localStorage.setItem(key,JSON.stringify(Object.fromEntries(names)));render();
    }catch{showToast('Не удалось сохранить имя устройства.',true);}
    return;
  }
  const storeDevices=event.target.closest('[data-device-store]');
  if(storeDevices){
    const clear=storeDevices.dataset.deviceStore==='clear';
    if(!confirm(clear?'Очистить список в браузере?':'Сохранить текущие MAC и имена мостов в этом браузере?'))return;
    try{
      if(clear)localStorage.removeItem(deviceStorageKey());
      else localStorage.setItem(deviceStorageKey(),JSON.stringify([...new Set(state.networkInfo.clients.map(deviceId))]));
      render();
    }catch{showToast('Не удалось изменить список устройств.',true);}
    return;
  }
  const mode=event.target.closest('[data-log-mode]');
  if(mode){
    logMode=mode.dataset.logMode;
    for(const button of $$('[data-log-mode]'))button.setAttribute('aria-pressed',String(button===mode));
    refreshLogRows();
    return;
  }
  const lookup=event.target.closest('[data-domain-read]');
  if(lookup){
    const box=lookup.closest('.domain-setup'),out=box.querySelector('output');
    const use=box.querySelector('[data-domain-use]');
    lookup.disabled=true;use.disabled=true;delete use.dataset.base;out.textContent='Читаю имя роутера…';
    api('router-domain').then(info=>{
      if(!/^[a-z0-9-]+(?:\.[a-z0-9-]+){2,}$/i.test(info.domain))throw Error();
      out.textContent=info.domain+' · '+({cloud:'Облако',direct:'Прямой доступ'}[info.access]||'Авто')+(info.updated?'':' · регистрация не подтверждена');
      if(info.updated){use.dataset.base=info.domain;use.disabled=false;}
    }).catch(()=>{out.textContent='Домен недоступен. Проверьте регистрацию в интерфейсе роутера.';}).finally(()=>{lookup.disabled=false;});
    return;
  }
  const useDomain=event.target.closest('[data-domain-use]');
  if(useDomain){
    const label=useDomain.closest('.domain-setup').querySelector('[data-domain-label]').value.trim().toLowerCase();
    if(!/^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(label)||!useDomain.dataset.base)return showToast('Проверьте имя поддомена.',true);
    const input=useDomain.form.elements.remote;
    input.value=label+'.'+useDomain.dataset.base;input.focus();
    showToast('Проверьте правило HTTPS и сохраните настройки панели.');return;
  }
  const review=event.target.closest('[data-review-service]');
  if(review && availabilityDraft){
    const id=review.dataset.reviewService;
    if(['vpn','ntce'].includes(id)){
      availabilityDraft.services=availabilityDraft.services.filter(x=>x!==id);
      render();showToast('Проверка снята. Сохраните настройки наблюдения.');
    }
    return;
  }
  const ageButton=event.target.closest('[data-age]');
  if(ageButton){
    logAge=ageButton.dataset.age;
    state.logTopic='all';state.logSource='all';state.logLevel='all';state.search='';
    render();refreshLogRows();return;
  }
  if(event.target.closest('[data-panel-diagnose]')){
    if(diagnosticBusy||panelInstalling)return;
    diagnosticBusy=true;render();
    api('panel-diagnostics').then(r=>{diagnosticReport=r;},()=>{diagnosticReport={error:true};})
      .finally(()=>{diagnosticBusy=false;if(state.view==='logs')render();});
    return;
  }
  const topic=event.target.closest('[data-topic]');
  if(topic){
    state.logTopic=topic.dataset.topic;
    state.search='';state.logSource=state.logLevel='all';
    state.disclosures.logs=true;
    render();
    const disclosure=$('[data-disclosure-key="logs"]');
    disclosure.open=true;
    document.querySelector('[data-topic][aria-pressed="true"]').focus({preventScroll:true});
    return;
  }
  const binding=event.target.closest('[data-binding]');
  if(binding){
    const [protocol,port]=binding.dataset.binding.split('/');
    state.portPage=1;
    state.portProtocol=$('#portProtocol').value=protocol;
    state.portScope=$('#portScope').value='all';
    state.portSearch=$('#portSearch').value='#'+port;
    refreshPortResults();
    $('[data-disclosure-key="ports"]').open=true;
    $('#portSearch').focus({preventScroll:true});
    $('#portSearch').scrollIntoView({block:'center'});
    return;
  }
  const reference=event.target.closest('[data-port-reference]');
  if(reference) return changePortReview(reference.dataset.portReference);
  const portPage = event.target.closest('[data-port-page]');
  if (portPage) {
    state.portPage = Number(portPage.dataset.portPage);
    refreshPortResults();
    return;
  }
  const nav = event.target.closest('[data-view]'); if (nav) return navigate(nav.dataset.view);
  const jump = event.target.closest('[data-navigate]'); if (jump) return navigate(jump.dataset.navigate);
  if (event.target.closest('#refreshButton')) {
    if (state.view === 'network' && !dnsChanging) { loadDnsSettings(); loadNetworkInfo(); refreshDnsBenchmark(); }
    if (!state.busy && !state.refreshing && !snapshotInFlight) return fetchSnapshot(true);
    return;
  }
  const catalogPage = event.target.closest('[data-catalog-page]');
  if (catalogPage) return loadCatalog(state.catalogQuery, state.catalogCategory, Number(catalogPage.dataset.catalogPage));
  const processPage = event.target.closest('[data-process-page]');
  if (processPage) {
    state.processPage = Number(processPage.dataset.processPage);
    refreshProcessResults();
    return;
  }
  if (event.target.closest('[data-refresh-opkg]')) return refreshOpkg();
  if (event.target.closest('[data-web-health]')) return loadWebHealth();
  if (event.target.closest('[data-cron-load]')) return loadCron();
  if (event.target.closest('[data-cron-add]')) return addCron();
  const trackButton = event.target.closest('[data-cron-track]');
  if (trackButton) return setCronTracking(trackButton);
  if (event.target.closest('[data-log-hide]')) {
    hiddenLogs = hiddenLogs.size ? new Set() : new Set(state.data.logs.map(logKey));
    render(); return;
  }
  if (event.target.closest('[data-log-list]')) return manageLogs();
  const clearLog = event.target.closest('[data-log-clear]');
  if (clearLog) return manageLogs(clearLog.dataset.logClear);
  if (event.target.closest('[data-quick]')) return runAccessTests('quick','force');
  const zbutton = event.target.closest('[data-zoperation]');
  if (zbutton) return maintainZ2r(zbutton.dataset.zoperation);
  const notesButton = event.target.closest('[data-notes]');
  if (notesButton) return getNotes(notesButton.dataset.notes);
  if (event.target.closest('[data-versions]')) return checkVersions();
  const component = event.target.closest('[data-component-check]'); if (component) return checkComponent(component.dataset.componentCheck);
  if (event.target.closest('[data-zator-check]')) return checkZator(false);
  const sourceLink=event.target.closest('[data-source-link]');
  if (sourceLink) {
    state.logSource=sourceLink.dataset.sourceLink; state.logLevel='all'; state.disclosures.logs=true;
    navigate('logs'); return;
  }
  if (event.target.closest('[data-audit-refresh]')) return loadAudit();
  if (event.target.closest('[data-backup-export]')) return exportBackup();
  const backupPreview = event.target.closest('[data-backup-preview]'); if (backupPreview) return previewBackup(backupPreview.dataset.backupPreview);
  if (event.target.closest('[data-backup-restore]')) return restoreBackup();
  if (event.target.closest('[data-backup-close]')) { fileState.restore = null; render(); return; }
  if (event.target.closest('[data-files-refresh]')) return loadFiles(true);
  if (event.target.closest('[data-storage-health]')) return loadStorageHealth();
  if (event.target.closest('[data-start-dns-benchmark]')) return refreshDnsBenchmark(true);
  if (event.target.closest('[data-read-dns-benchmark]')) return refreshDnsBenchmark();
  if (event.target.closest('[data-read-dns-settings]')) return loadDnsSettings();
  const dnsChange = event.target.closest('[data-dns-change]');
  if (dnsChange) return changeDns(dnsChange);
  if (event.target.closest('[data-probe-all]')) return runAccessTests('sites');
  if (event.target.closest('[data-probe-dns]')) return runAccessTests('dns');
  const siteTest = event.target.closest('[data-probe-site]');
  if (siteTest) return runAccessTests('sites', siteTest.dataset.probeSite);
  const pathJump=event.target.closest('[data-path-jump]');
  if(pathJump){
    const input=$('#networkProbeTarget');
    if(pathJump.dataset.pathJump)input.value=pathJump.dataset.pathJump;
    $('#pathPanel').scrollIntoView({block:'center'});input.focus({preventScroll:true});return;
  }
  if (event.target.closest('[data-network-probe]')) return probeNetwork();
  if (event.target.closest('[data-availability-save]')) return saveAvailability();
  if (event.target.closest('[data-availability-run]')) return runAvailability();
  const historyToggle = event.target.closest('[data-history-toggle]'); if (historyToggle) return setHistoryMode(historyToggle.dataset.historyToggle === 'on');
  if (event.target.closest('[data-file-search]')) { fileState.query = $('#fileSearch')?.value || ''; fileState.page = 1; return loadFiles(); }
  const filePage = event.target.closest('[data-file-page]'); if (filePage) { fileState.page = Number(filePage.dataset.filePage); return loadFiles(); }
  if (event.target.closest('[data-file-up]')) { if (!canLeaveEditor()) return; fileState.editor = null; fileState.path = fileState.path.split('/').slice(0, -1).join('/'); fileState.page = 1; fileState.query = ''; return loadFiles(); }
  if (event.target.closest('[data-file-mkdir]')) return makeFileDirectory();
  if (event.target.closest('[data-file-save]')) return saveFile();
  if (event.target.closest('[data-file-close]')) { if (canLeaveEditor()) { fileState.editor = null; render(); } return; }
  const crumb = event.target.closest('[data-depth]');
  if (crumb && !fileState.loading && canLeaveEditor()) {
    fileState.editor = null; fileState.path = fileState.path.split('/').slice(0,Number(crumb.dataset.depth)).join('/');
    fileState.page = 1; fileState.query = ''; return loadFiles();
  }
  const fileDir = event.target.closest('[data-file-dir]'); if (fileDir) { if (!canLeaveEditor()) return; fileState.editor = null; fileState.path = filePath(fileDir.dataset.fileDir); fileState.page = 1; fileState.query = ''; return loadFiles(); }
  const fileOpen = event.target.closest('[data-file-open]'); if (fileOpen) return openFile(fileOpen.dataset.fileOpen);
  const fileDownload = event.target.closest('[data-file-download]'); if (fileDownload) return downloadFile(fileDownload.dataset.fileDownload);
  if (event.target.closest('[data-panel-check]')) return loadPanelRelease(true);
  if (event.target.closest('[data-xkeen-check]')) return checkXkeen(false);
  if (event.target.closest('[data-xkeen-update]')) return updateXkeen();
  const service = event.target.closest('[data-service]'); if (service) return runService(service.dataset.service, service.dataset.operation);
  const installButton = event.target.closest('[data-install-package]'); if (installButton) return installPackage(installButton.dataset.installPackage, installButton.dataset.version, installButton.dataset.feed);
  const removeButton = event.target.closest('[data-remove-package]'); if (removeButton) return removePackage(removeButton.dataset.removePackage);
  const packageButton = event.target.closest('[data-package]'); if (packageButton) return updatePackage(packageButton.dataset.package, packageButton.dataset.version);
});
$('#viewContent').addEventListener('input', (event) => {
  if(event.target.id==='deviceQuery'){
    deviceQuery=event.target.value;
    for(const row of $$('[data-device-row]'))row.hidden=!deviceMatch(row.textContent);
    return;
  }
  if(event.target.id==='trendPoint'){
    const rows=trendSeries(trendSamples,trendMode,trendMinutes);
    const point=rows[Number(event.target.value)];
    if(!point||rows.length<2)return;
    const label=trendReading(point,trendMode==='network');
    $('#trendReading').textContent=label;
    event.target.setAttribute('aria-valuetext',label);
    const marker=$('#trendMarker');
    marker.hidden=false;
    marker.style.left=100*(point.time-rows[0].time)/(rows.at(-1).time-rows[0].time)+'%';
    return;
  }
  if (event.target.id === 'fileSearch') fileState.query = event.target.value;
  if (event.target.id === 'availabilityTarget' && availabilityDraft) availabilityDraft.target = event.target.value;
  if (event.target.id === 'fileEditor' && fileState.editor) { fileState.editor.text = event.target.value; fileState.editor.dirty = true; }
  if (event.target.id === 'cronSchedule') cronDraft.schedule = event.target.value;
  if (event.target.id === 'cronCommand') cronDraft.command = event.target.value;
  if (event.target.id === 'packageSearch') {
    state.search = event.target.value; $('#packageRows').innerHTML = packageRows(state.data.packages, state.data.upgrades, state.search, $('#packageCategory')?.value || 'all');
    const disclosure = $('[data-disclosure-key="packages"]'); if (disclosure) disclosure.open = true;
    $('#packageDisclosureLabel').textContent = `Показать пакеты · ${state.data.packages.filter((item) => `${item.name} ${item.version}`.toLowerCase().includes(state.search.toLowerCase()) && (state.packageCategory === 'all' || packageCategory(item.name) === state.packageCategory)).length}`;
  } else if (event.target.id === 'packageCatalogSearch') {
    scheduleCatalogSearch(event.target.value);
  } else if (event.target.id === 'processSearch') {
    state.search = event.target.value; state.processPage = 1; refreshProcessResults();
    const disclosure = $('[data-disclosure-key="processes"]'); if (disclosure) disclosure.open = true;
  } else if (event.target.id === 'portSearch') {
    state.portSearch = event.target.value; state.portPage = 1; refreshPortResults();
    const disclosure = $('[data-disclosure-key="ports"]'); if (disclosure) disclosure.open = true;
  } else if (event.target.id === 'logSearch') {
    state.search = event.target.value; refreshLogRows();
  }
});
$('#viewContent').addEventListener('keydown', (event) => {
  if (event.key === 'Enter' && event.target.id === 'fileSearch' && !fileState.loading) {
    event.preventDefault();
    fileState.page = 1;
    loadFiles();
  }
});
$('#viewContent').addEventListener('change', (event) => {
  if (event.target.matches('[data-availability-service]') && availabilityDraft) { const id = event.target.dataset.availabilityService; availabilityDraft.services = event.target.checked ? [...new Set([...availabilityDraft.services, id])] : availabilityDraft.services.filter((value) => value !== id); render(); return; }
  if (event.target.id==='forceOptional' && availabilityDraft) availabilityDraft.forceOptional=event.target.checked;
  if (event.target.id === 'availabilityRestart' && availabilityDraft) { availabilityDraft.autoRestart = event.target.checked; render(); return; }
  if(event.target.matches('[data-recovery-id]')&&availabilityDraft){
    const id=event.target.dataset.recoveryId;
    const ids=new Set(availabilityDraft.observeOnly||[]);
    if(event.target.checked)ids.delete(id);else ids.add(id);
    availabilityDraft.observeOnly=[...ids];render();return;
  }
  if (event.target.id === 'availabilityNetwork' && availabilityDraft) { availabilityDraft.network = event.target.checked; return; }
  if (event.target.matches('[data-restore-entry]') && fileState.restore) { const entry = event.target.dataset.restoreEntry; const chosen = fileState.restore.selected; fileState.restore.selected = event.target.checked ? [...new Set([...chosen, entry])] : chosen.filter((value) => value !== entry); return; }
  if (event.target.id === 'fileUpload') return uploadFiles([...event.target.files]);
  if (event.target.id === 'fileVolume') { if (!canLeaveEditor()) { event.target.value = fileState.volume; return; } fileState.editor = null; fileState.restore = null; fileState.volume = event.target.value; fileState.path = ''; fileState.page = 1; fileState.query = ''; return loadFiles(); }
  if (event.target.id === 'fileSort') { fileState.sort = event.target.value; fileState.page = 1; return loadFiles(); }
  if (event.target.id === 'packageCategory') {
    state.packageCategory = event.target.value;
    $('#packageRows').innerHTML = packageRows(state.data.packages, state.data.upgrades, state.search, state.packageCategory);
    $('#packageDisclosureLabel').textContent = `Показать пакеты · ${state.data.packages.filter((item) => `${item.name} ${item.version}`.toLowerCase().includes(state.search.toLowerCase()) && (state.packageCategory === 'all' || packageCategory(item.name) === state.packageCategory)).length}`;
    const disclosure = $('[data-disclosure-key="packages"]'); if (disclosure) disclosure.open = true;
  }
  if (event.target.id === 'catalogCategory') loadCatalog(state.catalogQuery, event.target.value);
  if (event.target.id === 'processSort') { state.processSort = event.target.value; state.processPage = 1; refreshProcessResults(); const disclosure = $('[data-disclosure-key="processes"]'); if (disclosure) disclosure.open = true; }
  if (event.target.id === 'portProtocol') { state.portProtocol = event.target.value; state.portPage = 1; refreshPortResults(); const disclosure = $('[data-disclosure-key="ports"]'); if (disclosure) disclosure.open = true; }
  if(event.target.id==='rssLimit')return restartRss(Number(event.target.value));
  if(event.target.id==='eventWindow'){
    const seconds=Number(event.target.value);
    if(!contextWindows.has(seconds))return;
    contextSeconds=seconds;
    for(const group of $$('#logRows [data-event-group][open]'))group.querySelector('.event-body').innerHTML=issueDetail(Number(group.dataset.eventGroup));
    return;
  }
  if(['trendMode','trendMinutes'].includes(event.target.id)){
    if(event.target.id==='trendMode')trendMode=event.target.value;else trendMinutes=Number(event.target.value);
    $('#sessionTrends').innerHTML=trendPanel();
    document.getElementById(event.target.id).focus({preventScroll:true});
    return;
  }
  if(event.target.id==='portGrowth') return changePortReview(null,Number(event.target.value));
  if (event.target.id === 'portScope') { state.portScope = event.target.value; state.portPage = 1; refreshPortResults(); const disclosure = $('[data-disclosure-key="ports"]'); if (disclosure) disclosure.open = true; }
  if (event.target.id === 'logLevel') {
    state.logLevel = event.target.value; refreshLogRows();
  }
  if (event.target.id === 'logSource') {
    state.logSource = event.target.value; refreshLogRows();
  }
});

function drawSiteEditor() {
  $('#sitePreset').innerHTML='<option value="">Свой домен</option>'+builtinSites.filter(([id])=>!draftSites.some(s=>s.id===id)).map(([id,name])=>`<option value="${id}">${esc(name)}</option>`).join('');
  $('#siteDomain').disabled=false;
  $('#siteRows').innerHTML=draftSites.map(({id,quick,route},i)=>{
    const name=esc(builtinSites.find(row=>row[0]===id)?.[1]||id.slice(4));
    return `<div class="site-row"><b>${name}</b><select aria-label="Маршрут ${name}" data-route="${i}">${[['both','Оба, если есть Mihomo'],['direct','Только напрямую'],['proxy','Только Mihomo']].map(([key,title])=>`<option value="${key}" ${route===key?'selected':''}>${title}</option>`).join('')}</select><label><input type="checkbox" data-overview="${i}" ${quick?'checked':''}> Обзор</label><button class="mini-button" data-drop-site="${i}">Убрать</button></div>`;
  }).join('')||'Проверки сайтов отключены';
}
document.addEventListener('click',async e=>{
  if (!e.target.closest('[data-sites-edit]')) return;
  try {
    const config=await api('site-config');
    draftSites=config.sites;
    $('#sitesMessage').textContent='';
    $('#routeHelp').textContent=(config.mihomo?'Mihomo запущен. ':'Mihomo не обнаружен. ')+'При выборе «Только Mihomo» прямых запросов не будет даже при остановке прокси.';
    drawSiteEditor();
    $('#siteDialog').showModal();
  } catch(err){showToast(err.message,true);}
});
$('#sitesClose').onclick=()=>$('#siteDialog').close();
$('#siteRows').onchange=({target:t})=>{
  if(t.matches('[data-route]')) draftSites[t.dataset.route].route=t.value;
  if(t.matches('[data-overview]')) draftSites[t.dataset.overview].quick=t.checked;
};
$('#siteRows').onclick=({target:t})=>{
  if(t.matches('[data-drop-site]')) { draftSites.splice(+t.dataset.dropSite,1); drawSiteEditor(); }
};
$('#sitePreset').onchange=e=>$('#siteDomain').disabled=!!e.target.value;
$('#siteAdd').onsubmit=e=>{
  e.preventDefault();
  const host=$('#siteDomain').value.trim().toLowerCase();
  const id=$('#sitePreset').value||'web-'+host;
  if(draftSites.length>=32 || draftSites.some(s=>s.id===id) || (id.startsWith('web-')&&!/^[a-z0-9.-]+[.][a-z]{2,}$/.test(host))) {
    $('#sitesMessage').textContent='Укажите новый домен без пути. Лимит 32 сайта.'; return;
  }
  draftSites.push({id,route:'both',quick:false});
  $('#siteDomain').value=''; $('#sitesMessage').textContent=''; drawSiteEditor();
};
$('#sitesSave').onclick=async e=>{
  if(accessTests.running) { $('#sitesMessage').textContent='Дождитесь окончания проверки.'; return; }
  if(!confirm('Сохранить маршруты для панели и фоновых проверок?')) return;
  const button=e.target; button.disabled=true;
  try {
    applySites(await api('site-save',{sites:draftSites},'sites=1'));
    accessTests.sites.clear(); accessTests.comparisons.clear();
    $('#siteDialog').close(); render(); showToast('Список сайтов сохранён.');
  } catch(err){$('#sitesMessage').textContent=err.message;} finally {button.disabled=false;}
};

const iconPaths={
  overview:'M3 3h7v7H3z M14 3h7v7h-7z M3 14h7v7H3z M14 14h7v7h-7z',
  network:'M9 3h6v5H9z M3 16h6v5H3z M15 16h6v5h-6z M12 8v4 M6 16v-4h12v4',
  logs:'M5 3h14v18H5z M9 8h6 M9 12h6 M9 16h4',
  ports:'M4 4h16v12h-5v4H9v-4H4z M8 8v3 M12 8v3 M16 8v3',
  history:'M3 12a9 9 0 1 1 2.64 6.36 M3 6v6h6 M12 7v5l3 2',
  files:'M3 5h7l2 3h9v12H3z M3 11h18',
  apps:'M4 4h16v6H4z M4 14h16v6H4z M8 7h1 M8 17h1',
  packages:'M3 7l9-5 9 5v10l-9 5-9-5z M3 7l9 5 9-5 M12 12v10 M8 4.5l9 5',
  maintenance:'M4 7h4m4 0h8M4 17h8m4 0h4 M8 5h4v4H8z M12 15h4v4h-4z',
  cpu:'M5 5h14v14H5z M9 9h6v6H9z M9 2v3m6-3v3M9 19v3m6-3v3M2 9h3m-3 6h3M19 9h3m-3 6h3',
  ram:'M2 6h20v11H2z M6 10v3m4-3v3m4-3v3m4-3v3M6 17v2m4-2v2m4-2v2m4-2v2',
  disk:'M3 13l3-9h12l3 9v6H3z M3 13h18 M16 16h1',
  clock:'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0M12 7v5l4 2',
  more:'M4 12h1m6.5 0h1m6.5 0h1',
  external:'M14 4h6v6M20 4l-10 10M10 5H4v15h15v-6',
  shield:'M12 2l8 3v6q0 7-8 11-8-4-8-11V5z M8 12l3 3 5-6'
};
function glyph(key){
  return `<svg aria-hidden="true" width="19" height="19" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path d="${iconPaths[key]}"/></svg>`;
}
const moreMenu=$('#moreMenu');
for(const button of $$('.navigation [data-view], .mobile-nav button')){
  $('.nav-icon',button).innerHTML=glyph(button.dataset.view||'more');
  if(button.closest('.navigation')){
    const link=button.cloneNode(true);
    $('.nav-count',link)?.remove();
    $('#moreLinks').append(link);
  }
}
$('#moreViews').onclick=()=>moreMenu.showModal();
$('#closeMore').onclick=()=>moreMenu.close();
moreMenu.onclick=e=>{if(e.target.closest('[data-view]')||e.target===moreMenu)moreMenu.close();};
$('.top-actions').prepend($('#panelVersion'));

const fastLinks={
  health:['Состояние служб','apps','healthBlock','инциденты автовосстановление мониторинг'],
  copies:['Резервные копии','maintenance','copies','бэкап backup восстановление'],
  bot:['Telegram','maintenance','bot','бот оповещения уведомления'],
  owner:['Настройки владельца','maintenance','owner','токен доступ'],
  audit:['Журнал действий','maintenance','audit','аудит'],
  schedule:['Расписание cron','apps','scheduleBlock','задания планировщик'],
  versions:['Версии компонентов','apps','versionBlock','обновления прошивка'],
  panels:['Веб-панели','apps','webBlock','доступность'],
  profiles:['Профили','maintenance','profiles','перенос миграция интеграции json'],
  processes:['Процессы','apps','processBlock','процессор память cpu rss рост утечка'],
  sites:['Проверки сайтов','network','accessDiagnostics','youtube интернет'],
  dns:['DNS роутера','network','dnsPanel','резолвер'],
  benchmark:['Сравнение DNS','network','dnsBenchmark','doh dot скорость'],
  path:['Маршрут и связь','network','pathPanel','шлюз ping ip'],
  prefs:['Настроить обзор','overview','','блоки цвет оформление тема']
};
function shortcutName(key){
  return ({copies:'Копии',health:'Состояние служб',owner:'Настройки',versions:'Версии',schedule:'Cron',processes:'Процессы',sites:'Сайты',benchmark:'Сравнить DNS',path:'Маршрут'})[key]||fastLinks[key][0];
}
function fastNavigate(key){
  const [,view,anchor]=fastLinks[key];
  navigate(view);
  if(state.view!==view)return;
  if(view==='maintenance')selectPane(anchor);
  if(key==='prefs'){ $('[data-dashboard]')?.click();return; }
  const node=view==='maintenance'?$('[data-pane="'+anchor+'"]'):document.getElementById(anchor);
  if(!node)return;
  node.tabIndex=-1;
  node.focus({preventScroll:true});
  node.scrollIntoView({block:'start',behavior:'instant'});
}
const finder=$('#finder'),findQuery=$('#findQuery'),findResults=$('#findResults');
let findMatches=[],findIndex=0;
function drawFinder(){
  const tokens=findQuery.value.toLowerCase().trim().split(/\s+/);
  const items=[
    ...Object.entries(views).map(([view,[title,heading]])=>({title,kind:'Раздел',terms:heading+' '+view,view})),
    ...Object.entries(fastLinks).map(([key,[title,view,,terms]])=>({title,kind:views[view][0],terms,key})),
    ...(state.data?.services||[]).map(s=>({title:s.name,kind:'Служба',terms:[s.id,s.detail,s.port,s.group].join(' '),service:s.id}))
  ];
  findMatches=items.filter(item=>tokens.every(t=>(item.title+' '+item.terms+' '+item.kind).toLowerCase().includes(t)));
  findIndex=0;
  findResults.innerHTML=findMatches.map((item,i)=>`<button type="button" data-result="${i}" class="${i?'':'chosen'}"><span>${esc(item.title)}</span><small>${esc(item.kind)} ↗</small></button>`).join('')||'<p>Совпадений нет. Попробуйте название службы или порт.</p>';
  findResults.scrollTop=0;
}
function jumpToService(id){
  const group=serviceGroups(state.data.services).find(g=>g.services.some(s=>s.id===id));
  if(!group)return;
  // render() captures the old disclosure state before replacing the cards.
  const current=document.getElementById('service-group-'+group.id);
  if(current)current.open=true;
  state.disclosures['service-group:'+group.id]=true;
  navigate('apps',id);
  if(state.view!=='apps')return;
  const node=document.getElementById('service-card-'+id);
  if(!node)return;
  node.tabIndex=-1;
  node.focus({preventScroll:true});
  node.scrollIntoView({block:'center',behavior:'instant'});
}
function chooseResult(index){
  const item=findMatches[index];if(!item)return;
  finder.close();
  if(item.service)jumpToService(item.service);
  else if(item.key)fastNavigate(item.key);
  else navigate(item.view);
}
$('#findOpen').onclick=()=>{
  if(!state.data)return showToast('Сводка роутера ещё не загружена.',true);
  findQuery.value='';drawFinder();finder.showModal();findQuery.focus();
};
$('#findClose').onclick=()=>finder.close();
findQuery.oninput=drawFinder;
findQuery.onkeydown=e=>{
  if(e.isComposing)return;
  if(e.key==='Escape'){e.preventDefault();finder.close();return;}
  if(e.key==='Enter'){e.preventDefault();chooseResult(findIndex);return;}
  if(!['ArrowDown','ArrowUp'].includes(e.key)||!findMatches.length)return;
  e.preventDefault();
  findResults.children[findIndex].classList.remove('chosen');
  findIndex=(findIndex+(e.key==='ArrowDown'?1:-1)+findMatches.length)%findMatches.length;
  const row=findResults.children[findIndex];row.classList.add('chosen');row.scrollIntoView({block:'nearest'});
};
findResults.onclick=e=>{const btn=e.target.closest('[data-result]');if(btn)chooseResult(+btn.dataset.result);};
document.addEventListener('keydown',e=>{
  if((e.ctrlKey||e.metaKey)&&e.code==='KeyK'&&!$('dialog[open]')){e.preventDefault();$('#findOpen').click();}
});
document.addEventListener('click',e=>{const btn=e.target.closest('[data-fast]');if(btn)fastNavigate(btn.dataset.fast);});

const preferences=$('#dashboardPrefs'), dashForm=$('#dashboardForm');
$('#closePrefs').onclick=()=>{applyAppearance(dashboardPrefs);preferences.close();};
function applyAppearance(source) {
  for(const key of ['theme','tone','density']){
    const value=typeof source[key]==='string'?source[key]:source[key].value;
    if(document.body.dataset[key]!==value) document.body.dataset[key]=value;
  }
}
dashForm.elements.theme.replaceChildren(...Object.entries(themeNames).map(([k,name])=>new Option(name,k)));
dashForm.addEventListener('change',e=>{
  if(['theme','tone','density'].includes(e.target.name))applyAppearance(dashForm.elements);
});
preferences.addEventListener('cancel',()=>applyAppearance(dashboardPrefs));
preferences.addEventListener('close',()=>{if(!preferences.open)applyAppearance(dashboardPrefs);});
dashForm.elements.automatic.onchange=e=>$('#serviceChoices').disabled=e.target.checked;
document.addEventListener('click',async event=>{
  const rescan=event.target.closest('[data-rescan]');
  if(rescan){
    if(state.busy||state.refreshing||panelInstalling)return showToast('Дождитесь завершения операции.',true);
    rescan.disabled=true;
    try {
      await fetchSnapshot(true);
      if(!state.error)showToast(`Найдено служб · ${state.data.services.length}`);
    } finally {rescan.disabled=false;}
  }
  if(!event.target.closest('[data-dashboard]')) return;
  if(!state.data)return;
  fillPreferences(dashboardPrefs);
  preferences.showModal();
  preferences.scrollTop=0;
});
function orderRow(field,key,label,checked,locked=false){
  return `<div class="pref-row" draggable="${!locked}" data-locked="${locked}"><label><input type="checkbox" name="${field}" value="${esc(key)}" ${checked?'checked':''} ${locked?'disabled':''}>${esc(label)}${locked?' · закреплено':''}</label>
    ${locked?'':`<button type="button" data-move="-1" aria-label="Выше · ${esc(label)}">↑</button><button type="button" data-move="1" aria-label="Ниже · ${esc(label)}">↓</button>`}</div>`;
}
function drawWidgets(keys){
  $('#widgetChoices').innerHTML='<legend>Порядок блоков</legend>'+[...new Set([...keys,...widgetPresets.standard])].map(k=>orderRow('widget',k,widgetTitles[k],keys.includes(k))).join('');
  $$('.prefs-presets button').forEach(b=>b.setAttribute('aria-pressed',String(keys.join()===widgetPresets[b.dataset.preset].join())));
}
function fillPreferences(p){
  const form=dashForm.elements,list=state.data.services;
  drawWidgets(p.widgets);
  $('#shortcutRows').innerHTML=[0,1,2].map(n=>`<label>Кнопка ${n+1}<select name="shortcut" class="select-control"><option value="">Не показывать</option>${Object.entries(fastLinks).filter(([id])=>id!=='prefs').map(([id,[label]])=>`<option value="${id}" ${p.links[n]===id?'selected':''}>${esc(label)}</option>`).join('')}</select></label>`).join('');
  form.layout.value=p.layout;form.poll.value=String(p.poll);form.density.value=p.density;form.tone.value=p.tone;form.theme.value=p.theme;applyAppearance(p);
  const names=new Set(Object.keys(state.data.network.counters||state.data.network.rates).filter(id=>id!=='lo'));
  if(p.nic)names.add(p.nic);
  form.nic.replaceChildren(new Option('Самый активный',''),...[...names].map(id=>new Option(id,id)));
  form.nic.value=p.nic;
  form.automatic.checked=$('#serviceChoices').disabled=p.services===null;
  const pinned=list.filter(s=>s.mode==='pinned');
  const selected=p.services===null?list.filter(s=>s.mode!=='pinned').slice(0,Math.max(0,4-pinned.length)):p.services.map(id=>list.find(s=>s.id===id)).filter(Boolean);
  $('#serviceChoices').innerHTML='<legend>Приложения на обзоре</legend>'+[...new Set([...pinned,...selected,...list])].map(s=>orderRow('choice',s.id,s.name,pinned.includes(s)||selected.includes(s),pinned.includes(s))).join('');
}
$('#prefsReset').onclick=()=>fillPreferences({links:defaultLinks,widgets:widgetPresets.standard,poll:20,layout:'auto',density:'regular',theme:'classic',tone:'mint',nic:'',services:null});
function clearPreset(){ $$('.prefs-presets button').forEach(b=>b.setAttribute('aria-pressed','false')); }
$('#widgetChoices').onchange=clearPreset;
dashForm.addEventListener('click',e=>{
  const preset=e.target.closest('[data-preset]');
  if(preset)return drawWidgets(widgetPresets[preset.dataset.preset]);
  const btn=e.target.closest('[data-move]');
  if(!btn)return;
  const row=btn.closest('.pref-row'),up=btn.dataset.move==='-1',other=up?row.previousElementSibling:row.nextElementSibling;
  if(!other?.matches('.pref-row[data-locked=false]'))return;
  if(up)other.before(row);else other.after(row);
  if(row.closest('#widgetChoices'))clearPreset();
  btn.focus();
});
let moving=null;
dashForm.ondragstart=e=>{
  moving=e.target.closest('.pref-row[draggable=true]');
  if(!moving||moving.closest('fieldset').disabled){e.preventDefault();return;}
  e.dataTransfer.effectAllowed='move';e.dataTransfer.setData('text/plain','');
};
dashForm.ondragover=e=>{if(moving)e.preventDefault();};
dashForm.ondrop=e=>{
  e.preventDefault();
  const other=e.target.closest('.pref-row[draggable=true]');
  if(!moving||!other||moving===other||moving.parentNode!==other.parentNode)return;
  const rect=other.getBoundingClientRect();
  if(e.clientY<rect.top+rect.height/2)other.before(moving);else other.after(moving);
  if(other.closest('#widgetChoices'))clearPreset();
};
dashForm.ondragend=()=>{moving=null;};
dashForm.onsubmit=e=>{
  e.preventDefault();
  const form=new FormData(dashForm),widgets=safeOrder(form.getAll('widget'));
  if(!widgets.length){ $('#widgetChoices input').focus();$('#widgetChoices input').setCustomValidity('Выберите хотя бы один блок');dashForm.reportValidity();$('#widgetChoices input').setCustomValidity('');return; }
  if(!widgets.includes('trends'))trendSamples.length=0;
  if(form.get('nic')!==dashboardPrefs.nic)for(const row of trendSamples){row.nic=row.rx=row.tx=undefined;}
  dashboardPrefs={widgets,links:[...new Set(form.getAll('shortcut').filter(Boolean))],nic:form.get('nic'),layout:form.get('layout'),theme:form.get('theme'),tone:form.get('tone'),density:form.get('density'),poll:Number(form.get('poll')),services:form.has('automatic')?null:form.getAll('choice')};
  try {localStorage.setItem(prefsKey,JSON.stringify(dashboardPrefs));}
  catch {showToast('Браузер запретил сохранение. Выбор действует до перезагрузки.',true);}
  sampleTrends(state.data);
  preferences.close(); render();
};

const registryDialog=$('#registryDialog'), registryForm=$('#registryForm'), fields=registryForm.elements;
let registryDraft;
const option=(key,name)=>`<option value="${esc(key)}">${esc(name)}</option>`;
function registryProfileHelp(){
  $('#profileHelp').textContent=profiles[fields.profile.value].help+' Профиль общий для всех браузеров. Расписание cron и Telegram задаётся отдельно.';
}
function drawRegistryItem(){
  const id=fields.pick.value;
  const item=registryDraft.items.find(row=>row.id===id);
  const base=state.data.rawServices.find(row=>row.id===id);
  const custom=!id||id.startsWith('custom-');
  for(const name of ['detail','port','scheme','group','process'])fields[name].value=item?.[name]??'';
  fields.title.value=item?.name||'';
  fields.title.placeholder=base?.name||'Название';
  fields.detail.placeholder=base?.detail||'Автоматически';
  fields.port.placeholder=String(base?.port||'Автоматически');
  fields.mode.value=item?.mode||'auto';
  fields.title.required=fields.process.required=custom;
  fields.process.disabled=!custom;
  fields.process.placeholder=custom?'Имя из списка процессов':'Определяется службой';
  $('#registryHint').textContent=custom?'Ручная карточка показывает состояние процесса и при наличии его TCP-порт. Команды запуска и остановки недоступны.':base?'Источник · '+(base.packageName||base.scriptName||base.id):'Приложение сейчас не обнаружено. Настройки сохранятся до его возвращения.';
  $('#registryReset').disabled=!item;
  $('#registryReset').textContent=custom?'Удалить карточку':'Сбросить настройки';
  $('#registryResult').textContent='';
}
document.addEventListener('click',event=>{
  if(!event.target.closest('[data-registry]'))return;
  const d=state.data;
  if(d.registry?.invalid)return showToast('Не удалось прочитать registry.json. Проверьте копию настроек.',true);
  registryDraft=d.registry||{revision:0,items:[]};
  const names=new Map(d.allServices.map(s=>[s.id,s.name+(s.mode==='hidden'?' · скрыто':'')]));
  for(const item of registryDraft.items)if(!names.has(item.id))names.set(item.id,(item.name||item.id)+' · отсутствует');
  fields.pick.innerHTML=[...names].map(([id,name])=>option(id,name)).join('')+option('','＋ Новая карточка');
  fields.group.innerHTML=option('','Автоматически')+serviceGroupMeta.map(group=>option(group.id,group.name)).join('')+option('other','Другие службы');
  fields.profile.value=d.profile;
  $('#registryProcesses').innerHTML=[...new Set(d.processes.map(p=>p.name))].filter(n=>/^[A-Za-z0-9._+-]+$/.test(n)).sort().map(n=>option(n,n)).join('');
  registryProfileHelp();drawRegistryItem();registryDialog.showModal();
});
fields.pick.onchange=drawRegistryItem;
fields.profile.onchange=registryProfileHelp;
$('#registryClose').onclick=()=>registryDialog.close();
async function saveRegistry(reset){
  const id=fields.pick.value||'custom-'+Date.now();
  const items=registryDraft.items.filter(row=>row.id!==id);
  if(!reset){
    const item={id,mode:fields.mode.value,group:fields.group.value,name:fields.title.value.trim(),detail:fields.detail.value.trim(),
      process:fields.process.value.trim(),port:fields.port.value?Number(fields.port.value):null,scheme:fields.scheme.value};
    if(item.scheme&&!item.port&&!state.data.allServices.find(row=>row.id===id)?.port){
      $('#registryResult').textContent='Для веб-интерфейса укажите TCP-порт.';return;
    }
    if(item.name||item.detail||item.group||item.scheme||item.port||item.process||item.mode!=='auto')items.push(item);
  }
  if(!confirm('Сохранить общий профиль и настройки выбранной карточки на роутере?'))return;
  const buttons=$$('button',registryForm);
  buttons.forEach(b=>b.disabled=true);
  try{
    const saved=await api('registry-save',{revision:registryDraft.revision,profile:fields.profile.value,items},'registry=1');
    const data=state.data;
    data.registry=saved;resolveRegistry(data);data.alerts=buildAlerts(data);
    registryDialog.close();render();showToast('Настройки приложений сохранены.');
  }catch(error){$('#registryResult').textContent=error.message;}
  finally{buttons.forEach(b=>b.disabled=false);}
}
registryForm.onsubmit=e=>{e.preventDefault();saveRegistry(false);};
$('#registryReset').onclick=()=>saveRegistry(true);

// Release listeners
$('#releaseDialog').addEventListener('click',e=>{ if(e.target.closest('[data-versions]')) loadPanelVersions(); });
$('#releaseDialog').addEventListener('change',e=>{
  if(e.target.id!=='versionChoice') return;
  selectedVersion=e.target.value; panelResult=''; drawPanelRelease();
  $('#versionChoice')?.focus();
});
$('#panelVersion').addEventListener('click',()=>{
  $('#releaseDialog').showModal();
  drawPanelRelease();
  if (panelRelease?.latest && !panelRelease.notes && panelRelease.mode!=='off') loadPanelRelease(true);
  else if (!panelInstalling && Date.now()-lastPanelRead>60000) loadPanelRelease();
});
$('#releaseDialog').addEventListener('close',()=>{ selectedVersion=''; versionList=null; $('#panelRelease').replaceChildren(); });
$('#releaseDialog').addEventListener('submit',e=>{ if (e.target.id==='panelInstall') installPanelRelease(e); });
$('#routerAddress').textContent = location.hostname;
$('#accessRoute').textContent = location.protocol === 'https:' ? 'HTTPS' : 'Локальная сеть';
api('site-config').then(applySites).catch(err=>showToast(err.message,true)).finally(()=>fetchSnapshot());
loadPanelRelease();
document.addEventListener('change',event=>{
  if(event.target.id!=='dnsSite'||accessTests.running)return;
  accessTests.dnsSite=event.target.value;
  accessTests.dns.clear();
  $('#accessDiagnostics').innerHTML=accessDiagnostics();
  $('#dnsSite').focus({preventScroll:true});
});
let lastBackgroundRead=0;
function effectivePoll(){
  if(state.data?.profile==='manual')return 0;
  return dashboardPrefs.poll && Math.max(profiles[state.data?.profile||'standard'].min,dashboardPrefs.poll,['files','maintenance','packages','history','network'].includes(state.view)?60:20);
}
setInterval(() => {
  const interval=effectivePoll()*1000;
  if (panelInstalling || !interval || document.hidden || Date.now()-lastBackgroundRead < interval-1000) return;
  if (Date.now()-lastPanelRead>=300000 && !$('#releaseDialog').open) loadPanelRelease();
  fetchSnapshot();
}, 20000);
setInterval(() => { if (!panelInstalling && effectivePoll() && !document.hidden && state.view==='apps' && !state.busy) loadAvailability(false); }, 300000);
document.addEventListener('visibilitychange', () => {
  if (!panelInstalling && !document.hidden && effectivePoll()) {
    if(Date.now()-lastBackgroundRead>=effectivePoll()*1000-1000) fetchSnapshot();
    if (Date.now()-lastPanelRead>=300000 && !$('#releaseDialog').open) loadPanelRelease();
    if (state.view === 'network') refreshDnsBenchmark();
  }
});
