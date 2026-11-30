const slide = document.querySelector('#slide');
const status = document.querySelector('#status');
const position = document.querySelector('#position');
const previous = document.querySelector('#previous');
const next = document.querySelector('#next');
const present = document.querySelector('#present');
const captionControls = document.querySelector('#captions');
const languageSelect = document.querySelector('#language');
const overview = document.querySelector('#overview');
const exportedDeck = document.querySelector('#exported-deck');
const presenter = !exportedDeck && new URLSearchParams(location.search).get('presentation') !== '1';
const paneLanguage = !presenter && !exportedDeck && new URLSearchParams(location.search).get('pane');
const deckQuery = presenter ? '?presenter=1' : paneLanguage ? '?pane=1&language=' + encodeURIComponent(paneLanguage) : '';
let splitKey = '';
function updateSplit(languages) {
  const key = languages.join(',');
  if (key === splitKey) return;
  splitKey = key;
  document.querySelector('#split-presentation')?.remove();
  if (!languages.length) return;
  const grid = document.createElement('section');
  grid.id = 'split-presentation';
  grid.ariaLabel = 'Split presentation';
  for (const language of languages) {
    const frame = document.createElement('iframe');
    frame.title = languageLabel(language);
    frame.src = '?presentation=1&pane=' + encodeURIComponent(language) + location.hash;
    grid.append(frame);
  }
  document.body.append(grid);
}
const toolbar = presenter && (window.webkit?.messageHandlers?.slidesToolbar || window.chrome?.webview);
let lastToolbarState;
let gridLanguages = [];
function updateNativeToolbar() {
  if (!toolbar) return;
  const state = JSON.stringify({
    slide: current, step, position: position.value, previous: !previous.disabled, next: !next.disabled,
    nextTitle: next.title, language: languageSelect.value, gridLanguages,
    languages: Array.from(languageSelect.options, option => ({
      code: option.value, title: option.textContent
    }))
  });
  if (state !== lastToolbarState) toolbar.postMessage(state);
  lastToolbarState = state;
}
let queuedPosition = Promise.resolve();
let pendingUpdates = 0;
let stateVersion = 0;
let positionVersion = 0;
let audienceLanguage = 'original';
let availableLanguages;
let deck;
let observedDeckRevision;
let themeError;
let themeStyle;
let current = 1;
let step = 0;
let renderStep;
let displayedPage;
let previewedPage;
let previewStep;
let synchronizedPosition;
let pendingSourceSlide;
let sourceCursorRequest;
let refreshTimer;
let refreshingDeck = false;
let deckRefreshRequested = false;
let mermaid;
let diagramSequence = 0;
let timers;

async function request(query = '') {
  const response = await fetch('deck' + query, { cache: 'no-store' });
  if (!response.ok) throw new Error('Could not load the deck. Check the Markdown file.');
  return response;
}

async function drawDiagrams(container) {
  const diagrams = container.querySelectorAll('.elements-markdown-mermaid');
  if (!diagrams.length) return;
  if (!mermaid && window.mermaid) {
    window.mermaid.initialize({ startOnLoad: false, securityLevel: 'strict', flowchart: { htmlLabels: false } });
    mermaid = Promise.resolve(window.mermaid);
  }
  mermaid ??= new Promise((resolve, reject) => {
    const script = document.createElement('script');
    script.src = 'deck?asset=mermaid';
    script.onload = () => {
      window.mermaid.initialize({ startOnLoad: false, securityLevel: 'strict', flowchart: { htmlLabels: false } });
      resolve(window.mermaid);
    };
    script.onerror = reject;
    document.head.append(script);
  });

  for (const diagram of diagrams) {
    try {
      const renderer = await mermaid;
      if (!diagram.isConnected) continue;
      const { svg } = await renderer.render('diagram-' + ++diagramSequence, diagram.textContent);
      if (!diagram.isConnected) continue;
      const figure = document.createElement('figure');
      figure.className = 'diagram';
      figure.innerHTML = svg;
      diagram.replaceWith(figure);
    } catch {
      diagram.title = 'Mermaid could not render this diagram';
    }
  }
}

function codeRanges(code, group) {
  if (group === '*') return '';
  const lineCount = code.textContent.replace(/\n$/, '').split('\n').length;
  const highlights = group.split(',').flatMap(range => {
    const [first, last = first] = range.trim().split('-').map(Number);
    const end = Math.min(last, lineCount);
    if (first < 1 || first > end) return [];
    const top = first - 1;
    const height = end - first + 1;
    return [`linear-gradient(#cad9f3, #cad9f3) 0 ${top}lh / 100% ${height}lh no-repeat`];
  });
  return highlights.join(', ');
}

function codeInfo(code) {
  return code.getAttribute('class')?.match(/^language-([\w#+.-]+)(?:\s+\{([\d,|* -]+)\})?$/);
}

function prepareCode(code) {
  const info = codeInfo(code);
  if (!info) return [];
  const [, language, ranges] = info;
  code.className = 'language-' + language;
  if (window.hljs?.getLanguage(language)) window.hljs.highlightElement(code);
  return ranges?.split('|').map(group => codeRanges(code, group.trim())) ?? [];
}

function revealElements(container) {
  for (const group of container.querySelectorAll('[data-reveal="list"]')) {
    for (const item of group.querySelectorAll(':scope > :is(ul, ol) > li')) {
      item.dataset.reveal = 'click';
    }
  }
  return container.querySelectorAll('[data-reveal="click"], [data-reveal="after"], pre > code');
}

function quoteReveals(container) {
  return Array.from(container.querySelectorAll('.pull-quote [v-click], .pull-quote [v-click\\.hide], .pull-quote [data-quote-start]'), element => ({
    element,
    start: Number(element.getAttribute('v-click') ?? element.dataset.quoteStart ?? 0),
    end: Number(element.getAttribute('v-click.hide') ?? element.dataset.quoteEnd ?? Infinity),
  }));
}

function quoteStepCount(container) {
  return quoteReveals(container).reduce((max, {start, end}) =>
    Math.max(max, start, Number.isFinite(end) ? end : 0), 0);
}

function numberedReveals(container) {
  return Array.from(container.querySelectorAll('.slide-switch > [data-switch-start], [data-click-at], div[v-click]'), element => {
    const isCase = element.hasAttribute('data-switch-start');
    const start = Number(element.dataset.switchStart ?? element.dataset.clickAt ?? element.getAttribute('v-click'));
    const end = isCase ? Number(element.dataset.switchEnd) : Infinity;
    return {element, start, end, last: isCase ? end - 1 : start};
  });
}

function revealCount(page) {
  const template = document.createElement('template');
  template.innerHTML = page.html;
  let count = 0;
  for (const element of revealElements(template.content)) {
    if (element.dataset.reveal === 'click') count += Number(element.dataset.revealDelay ?? 1);
    else if (!element.dataset.reveal) count += (codeInfo(element)?.[2]?.split('|').length ?? 1) - 1;
  }
  return numberedReveals(template.content).reduce((max, reveal) => Math.max(max, reveal.last),
    Math.max(count, quoteStepCount(template.content)));
}

let chartModes = {};

function applyChartMode(chart, mode) {
  chart.classList.toggle('use-powerhouse', Boolean(mode & 1));
  chart.classList.toggle('use-categories', Boolean(mode & 2));
  for (const button of chart.querySelectorAll('button[data-chart-bit]')) {
    const bit = Number(button.dataset.chartBit);
    const on = Boolean(mode & bit);
    button.setAttribute('aria-pressed', String(on));
    button.textContent = bit === 1 ? 'Growth: ' + (on ? 'powerhouse' : 'momentum')
      : 'Categories: ' + (on ? 'on' : 'off');
  }
}

function syncChartModes(modes) {
  if (!modes) return;
  chartModes = modes;
  for (const chart of document.querySelectorAll('.growth-chart[data-chart-slide]'))
    applyChartMode(chart, chartModes[chart.dataset.chartSlide] ?? 0);
}

function prepareGrowthChart(container, page) {
  const chart = container.querySelector('.growth-chart');
  if (!chart) return;
  const number = deck.slides.indexOf(page) + 1;
  chart.dataset.chartSlide = number;
  const controls = document.createElement('div');
  controls.className = 'growth-controls';
  for (const bit of (chart.querySelector('.powerhouse-view') ? [2, 1] : [2])) {
    const button = document.createElement('button');
    button.type = 'button';
    button.dataset.chartBit = bit;
    button.disabled = container !== slide;
    button.addEventListener('click', event => {
      event.stopPropagation();
      const mode = (chartModes[number] ?? 0) ^ bit;
      syncChartModes({...chartModes, [number]: mode});
      if (!exportedDeck) publishState('slide=' + number + '&chartMode=' + mode, 'Could not synchronize the chart.');
    });
    controls.append(button);
  }
  chart.prepend(controls);
  applyChartMode(chart, chartModes[number] ?? 0);
}

function renderSlide(container, page) {
  container.innerHTML = page?.html ?? '';
  prepareGrowthChart(container, page);
  if (page?.ekon) {
    // Slidev treats a newline following an explicit break as a soft wrap.
    for (const br of container.querySelectorAll('p > br + br')) {
      if (br.nextSibling?.nodeType === Node.TEXT_NODE && br.nextSibling.textContent.startsWith('\n'))
        br.remove();
    }
  }
  for (const paragraph of container.querySelectorAll('p:has(> br)')) {
    if (!paragraph.textContent.trim() && Array.from(paragraph.children).every(child => child.localName === 'br')) {
      paragraph.classList.add('slide-break');
    }
  }
  container.toggleAttribute('data-ekon', Boolean(page?.ekon));
  container.dataset.layout = page?.layout ?? 'default';
  container.dataset.theme = page?.theme ?? '';
  container.scrollTop = 0;
  const style = page?.style ?? {};
  container.toggleAttribute('data-custom-style', Boolean(page?.style));
  const fonts = {
    myriad: 'myriad-pro, "Myriad Pro", system-ui, sans-serif',
    system: 'system-ui, sans-serif',
    serif: 'Georgia, serif',
    mono: 'Monaco, monospace'
  };
  container.style.setProperty('--deck-font', fonts[style.font] ?? '');
  container.style.setProperty('--deck-heading-font', fonts[style.headingFont] ?? '');
  container.style.setProperty('--deck-text-color', style.textColor ?? '');
  container.style.setProperty('--deck-background-color', style.backgroundColor ?? '');
  container.style.setProperty('--deck-accent-color', style.accentColor ?? '');
  container.style.setProperty('--deck-font-scale', style.scale ? style.scale / 100 : '');
  container.style.setProperty('--deck-spacing-scale', style.spacing ? style.spacing / 100 : '');
  container.style.backgroundImage = page?.background === 'false' ? 'none'
    : page?.background ? `url(${JSON.stringify(page.background)})` : '';

  const frame = container.parentElement;
  frame.querySelector('.slide-logo')?.remove();
  if (page?.logo) {
    const logo = document.createElement('img');
    logo.className = 'slide-logo';
    logo.src = page.logo;
    logo.alt = '';
    frame.append(logo);
  }

  const updates = [];
  let lastStep = 0;
  for (const element of revealElements(container)) {
    if (element.dataset.reveal) {
      if (element.dataset.reveal === 'click') lastStep += Number(element.dataset.revealDelay ?? 1);
      const revealAt = lastStep;
      updates.push(value => {
        element.classList.toggle('unrevealed', value < revealAt);
        element.inert = value < revealAt;
      });
    } else {
      const ranges = prepareCode(element);
      if (!ranges.length) continue;
      const start = lastStep;
      lastStep += ranges.length - 1;
      updates.push(value => {
        const index = Math.min(value - start, ranges.length - 1);
        element.style.background = ranges[index] ?? '';
      });
    }
  }

  for (const {element, start, end} of quoteReveals(container)) {
    lastStep = Math.max(lastStep, start, Number.isFinite(end) ? end : 0);
    updates.push(value => { element.hidden = value < start || value >= end; });
  }

  for (const {element, start, end, last} of numberedReveals(container)) {
    lastStep = Math.max(lastStep, last);
    updates.push(value => {
      const hidden = value < start || value >= end;
      element.classList.toggle('unrevealed', hidden);
      element.inert = hidden;
    });
  }

  const ready = page ? drawDiagrams(container) : Promise.resolve();
  return { ready, lastStep, apply: value => updates.forEach(update => update(value)) };
}

function updatePreview() {
  const moreToReveal = step < renderStep.lastStep;
  const page = deck?.slides[moreToReveal ? current - 1 : current];
  const preview = document.querySelector('#upcoming');
  const title = document.querySelector('#upcoming-title');
  const label = moreToReveal ? `Next Reveal (${step + 1} of ${renderStep.lastStep})` : 'Next Slide';
  if (title.textContent !== label) title.textContent = label;
  title.parentElement.hidden = !page;
  if (!previewStep || page !== previewedPage) {
    previewedPage = page;
    previewStep = renderSlide(preview, page);
  }
  previewStep.apply(moreToReveal ? step + 1 : 0);
}

function show(number, reveal = 0) {
  const count = deck?.slides.length ?? 0;
  const previousSlide = current;
  current = Math.max(1, Math.min(number, count));
  const page = deck?.slides[current - 1];
  const changedSlide = page && (!displayedPage || previousSlide !== current);
  if (!renderStep || page !== displayedPage) {
    displayedPage = page;
    renderStep = renderSlide(slide, page);
    if (presenter) {
      document.querySelector('#notes').innerHTML = page?.notes ?? '';
      const diagnostics = document.querySelector('#slide-diagnostics');
      if (diagnostics) {
        diagnostics.replaceChildren(...(page?.diagnostics ?? []).map(message => {
          const item = document.createElement('li');
          item.textContent = message;
          return item;
        }));
        diagnostics.hidden = !diagnostics.childElementCount;
      }
    }
  }
  step = Math.max(0, Math.min(reveal, renderStep.lastStep));
  renderStep.apply(step);
  if (presenter) updatePreview();
  if (timers) {
    if (changedSlide) timers.slide.reset();
    timers.update();
  }
  position.value = count ? `${current} / ${count}` : '';
  previous.disabled = current <= 1 && step === 0;
  const moreToReveal = step < renderStep.lastStep;
  next.disabled = current >= count && !moreToReveal;
  const nextLabel = moreToReveal ? 'Reveal next step' : 'Next slide';
  next.title = nextLabel + ' (→)';
  next.setAttribute('aria-label', nextLabel);
  updateNativeToolbar();
  if (count) history.replaceState(null, '', '#' + current + (step ? '.' + step : ''));
  const slideButtons = document.querySelectorAll('#slide-list button');
  slideButtons.forEach((button, index) => {
    if (index + 1 === current) button.setAttribute('aria-current', 'true');
    else button.removeAttribute('aria-current');
  });
}

function addressSlide() {
  const match = location.hash.match(/^#(\d+)(?:\.(\d+))?$/);
  return match ? [Number(match[1]), Number(match[2] ?? 0)] : [1, 0];
}

function navigate(number, reveal = 0) {
  show(number, reveal);
  if (!exportedDeck && deck?.slides.length) publishPosition(current, step);
}

function advance(direction) {
  const reveal = step + direction;
  if (reveal >= 0 && reveal <= renderStep.lastStep) navigate(current, reveal);
  else if (direction > 0 && current < (deck?.slides.length ?? 0)) navigate(current + 1);
  else if (direction < 0 && current > 1) navigate(current - 1, Infinity);
}

function updateOverview() {
  const list = document.querySelector('#slide-list');
  const content = document.createElement('template');
  list.replaceChildren();
  deck.slides.forEach((page, index) => {
    content.innerHTML = page.html;
    const title = content.content.querySelector('h1, h2, h3')?.textContent;
    const item = document.createElement('li');
    const button = document.createElement('button');
    button.type = 'button';
    button.textContent = title || `Slide ${index + 1}`;
    button.addEventListener('click', () => {
      overview.close();
      navigate(index + 1);
    });
    item.append(button);
    list.append(item);
  });
}

async function refresh() {
  clearTimeout(refreshTimer);
  if (refreshingDeck) {
    deckRefreshRequested = true;
    return;
  }
  refreshingDeck = true;
  const cursorRequest = sourceCursorRequest;
  try {
    const revision = deck ? await (await request(deckQuery + (deckQuery ? '&' : '?') + 'revision=1')).text() : null;
    const value = !deck || revision !== observedDeckRevision ? await (await request(deckQuery)).json() : undefined;
    const cursorSlide = cursorRequest === sourceCursorRequest ? cursorRequest?.slide : undefined;
    if (value) {
      observedDeckRevision = value.revision;
      themeError = value.styleError;
      if (!themeError || !value.themePackage || deck?.themePackage !== value.themePackage) {
        loadDeck(value, cursorSlide);
        if (cursorSlide) sourceCursorRequest = undefined;
      }
    } else if (cursorSlide && !themeError) {
      if (cursorSlide !== current) show(cursorSlide);
      sourceCursorRequest = undefined;
    }
    status.textContent = (presenter && themeError) || (deck.slides.length ? '' : 'Add a slide to the Markdown file.');
  } catch (error) {
    status.textContent = error.message;
  } finally {
    refreshingDeck = false;
    refreshTimer = setTimeout(refresh, deckRefreshRequested ? 0 : 1000);
    deckRefreshRequested = false;
  }
}

function installThemeCss(css) {
  if (!css && !themeStyle) return;
  themeStyle ??= document.head.appendChild(document.createElement('style'));
  if (!css) {
    themeStyle.textContent = '';
    return;
  }
  // Use parsed rules so a package cannot close the scope or add global selectors.
  const input = new CSSStyleSheet();
  input.replaceSync(css);
  const scopedRules = rules => Array.from(rules, rule => {
    if (rule instanceof CSSStyleRule) return rule.cssText;
    if (rule instanceof CSSMediaRule) return `@media ${rule.conditionText} { ${scopedRules(rule.cssRules)} }`;
    if (rule instanceof CSSSupportsRule) return `@supports ${rule.conditionText} { ${scopedRules(rule.cssRules)} }`;
    return '';
  }).join('\n');
  const fonts = Array.from(input.cssRules, rule => rule instanceof CSSFontFaceRule ? rule.cssText : '').join('\n');
  themeStyle.textContent = `${fonts}\n@scope (.slide) {\n${scopedRules(input.cssRules)}\n}`;
}

function loadDeck(value, sourceSlide = pendingSourceSlide) {
  installThemeCss(value.themeCss);
  deck = value;
  if (captionControls) captionControls.hidden = !(presenter && value.hasCaptionControls);
  document.title = deck.title + (presenter ? ' · Presenter' : ' · Presentation');
  if (presenter) {
    updateOverview();
    void updateLanguages(value);
  }
  if (sourceSlide) show(sourceSlide, sourceSlide === current ? step : 0);
  else show(...(synchronizedPosition ?? addressSlide()));
  pendingSourceSlide = undefined;
  synchronizedPosition = undefined;
}

function languageLabel(tag) {
  if (!tag) return 'Original';
  try {
    const name = new Intl.DisplayNames([tag], { type: 'language' }).of(tag) ?? tag;
    const locale = new Intl.Locale(tag);
    const region = locale.region ?? (locale.language === 'pap' ? 'CW' : locale.maximize().region);
    const flag = /^[A-Z]{2}$/.test(region ?? '')
      ? String.fromCodePoint(...Array.from(region, letter => 0x1F1E6 + letter.charCodeAt(0) - 65))
      : '';
    return flag ? `${flag} ${name}` : name;
  } catch {
    return tag;
  }
}

async function updateLanguages(value) {
  availableLanguages = undefined;
  const requestedGrid = value.gridLanguages || [];
  const source = value.sourceLanguage?.trim().toLowerCase();
  const variants = new Set([...(value.languages || []), ...requestedGrid.filter(tag => tag !== source)]);
  const counts = value.slides.map(revealCount);
  const available = await Promise.all(Array.from(variants, async tag => {
    try {
      const variant = await (await request('?pane=1&language=' + encodeURIComponent(tag))).json();
      return variant.language === tag && variant.slides.length === counts.length &&
        variant.slides.every((page, index) => revealCount(page) === counts[index]) ? tag : null;
    } catch {
      return null;
    }
  }));
  if (deck !== value) return;
  const compatible = new Set(available.filter(Boolean));
  gridLanguages = requestedGrid.filter(tag => tag === source || compatible.has(tag));
  const translations = (value.languages || []).filter(tag => compatible.has(tag));
  availableLanguages = ['original', ...translations];
  languageSelect.replaceChildren(new Option(languageLabel(value.sourceLanguage), 'original'),
    ...translations.map(tag => new Option(languageLabel(tag), tag)));
  languageSelect.hidden = translations.length === 0;
  syncLanguageSelect();
}

function syncLanguageSelect() {
  if (!presenter || !availableLanguages) return;
  if (!availableLanguages.includes(audienceLanguage)) {
    audienceLanguage = 'original';
    publishState('language=original', 'Could not restore the original audience language.');
  }
  languageSelect.value = audienceLanguage;
  updateNativeToolbar();
}

function openPresentation() {
  const name = 'slides-presentation-' + location.pathname.split('/')[2];
  const output = window.open(`?presentation=1${location.hash}`, name, 'popup,width=1280,height=720');
  output?.focus();
}

function openOverview() {
  if (!overview.open) {
    overview.showModal();
    overview.querySelector('[aria-current="true"]')?.focus();
  }
}

function publishPosition(slideNumber, reveal) {
  publishState(`slide=${slideNumber}&step=${reveal}`, 'Could not synchronize the presentation.');
}

function publishState(query, errorMessage) {
  pendingUpdates += 1;
  queuedPosition = queuedPosition.then(async () => {
    const response = await fetch('state?' + query, {method: 'POST'});
    if (!response.ok) throw new Error(errorMessage);
    const state = await response.json();
    if (pendingUpdates === 1) syncChartModes(state.chartModes);
    stateVersion = state.version;
    positionVersion = state.positionVersion ?? positionVersion;
    audienceLanguage = state.language ?? 'original';
    syncLanguageSelect();
  }).catch(error => {
    status.textContent = error.message;
    if (presenter) languageSelect.value = audienceLanguage;
  }).finally(() => {
    pendingUpdates -= 1;
  });
}

// Page incoming text against the audience window's actual font and width.
const captionOverlay = document.querySelector('#audience-caption');
let receivedCaption = '';
let pendingCaption = '';
let captionPageStarted = 0;

function showAudienceCaption(text, language) {
  const line = captionOverlay.firstElementChild;
  captionOverlay.lang = language || '';
  captionOverlay.hidden = !text;
  if (!text) {
    receivedCaption = pendingCaption = line.textContent = '';
    return;
  }
  if (text !== receivedCaption) {
    // The host bounds the transcript tail. Keep the overlap when it trims.
    let overlap = Math.min(receivedCaption.length, text.length);
    while (overlap && !text.startsWith(receivedCaption.slice(-overlap))) overlap--;
    pendingCaption += text.slice(overlap);
    receivedCaption = text;
  }
  if (!pendingCaption) return;
  const words = new Intl.Segmenter(language || undefined, {granularity: 'word'});
  for (const {segment} of words.segment(pendingCaption)) {
    const previous = line.textContent;
    line.textContent = previous + segment;
    if (line.offsetHeight > captionOverlay.clientHeight + 1 && previous.trim()) {
      if (performance.now() - captionPageStarted < 850) {
        line.textContent = previous;
        break;
      }
      line.textContent = segment.trimStart();
      captionPageStarted = performance.now();
    } else if (!previous.trim()) {
      captionPageStarted = performance.now();
    }
    pendingCaption = pendingCaption.slice(segment.length);
  }
}

let captionPushVersion = 0;
window.addEventListener('slides-caption', ({detail}) => {
  if (presenter) return;
  captionPushVersion++;
  showAudienceCaption(detail.text, detail.language);
});

let acknowledgedCountdown;
async function updateRecordingCountdown(state) {
  let badge = document.querySelector('#recording-countdown');
  if (!state.countdown || !deck) {
    badge?.remove();
    return;
  }
  if (!badge) {
    badge = document.createElement('output');
    badge.id = 'recording-countdown';
    badge.ariaLabel = 'Recording countdown';
    document.body.append(badge);
  }
  const number = String(state.countdown);
  if (badge.textContent !== number) badge.textContent = number;
  if (state.countdown === 3 && state.countdownID !== acknowledgedCountdown && badge.getBoundingClientRect().width > 0) {
    const response = await fetch('state?countdownShown=' + encodeURIComponent(state.countdownID), {method: 'POST'});
    if (response.ok) acknowledgedCountdown = state.countdownID;
  }
}

async function refreshPosition() {
  try {
    if (!pendingUpdates) {
      const captionVersion = captionPushVersion;
      const response = await fetch('state', {cache: 'no-store'});
      if (response.ok) {
        const state = await response.json();
        if (!presenter && !paneLanguage) {
          updateSplit(state.split || []);
          await updateRecordingCountdown(state);
        }
        if (!presenter && captionVersion === captionPushVersion) {
          if (paneLanguage) showAudienceCaption(state.splitCaptions?.[deck?.captionLanguage] || '', deck?.captionLanguage);
          else showAudienceCaption(state.caption || '', state.captionLanguage);
        }
        if (!pendingUpdates && state.version > stateVersion) {
          syncChartModes(state.chartModes);
          stateVersion = state.version;
          audienceLanguage = state.language ?? 'original';
          syncLanguageSelect();
          if (state.positionVersion > positionVersion) {
            positionVersion = state.positionVersion;
            if (deck) show(state.slide, state.step);
            else synchronizedPosition = [state.slide, state.step];
          }
        }
      }
    }
  } finally {
    setTimeout(() => void refreshPosition().catch(() => {}), 250);
  }
}

function clockTime(seconds) {
  const minutes = Math.floor(seconds / 60);
  return minutes + ':' + String(seconds % 60).padStart(2, '0');
}

function createTimer(name, plannedDuration) {
  const panel = document.querySelector(`[data-timer="${name}"]`);
  const elapsed = panel.querySelector('.timer-elapsed');
  const remaining = panel.querySelector('.timer-remaining');
  let started = performance.now();

  function update(now) {
    const seconds = Math.floor((now - started) / 1000);
    elapsed.value = `${clockTime(seconds)} elapsed`;
    const planned = plannedDuration();
    remaining.hidden = !planned;
    if (!planned) return;

    const left = planned - seconds;
    const percent = Math.ceil(Math.max(0, left) / planned * 100);
    const time = left >= 0 ? `${clockTime(left)} left` : `${clockTime(-left)} over`;
    remaining.value = `${time} · ${percent}% remaining`;
    remaining.classList.toggle('over-time', left < 0);
  }

  function reset() {
    started = performance.now();
    update(started);
  }

  panel.querySelector('button').addEventListener('click', reset);
  return { panel, update, reset };
}

function startTimers() {
  const presentationTimer = createTimer('deck', () => deck?.duration);
  const slideTimer = createTimer('slide', () => displayedPage?.duration);
  const timing = presentationTimer.panel.parentElement;
  function update() {
    presentationTimer.panel.hidden = !deck || deck.presentationTimer === false;
    slideTimer.panel.hidden = !deck || deck.slideTimer === false;
    timing.hidden = presentationTimer.panel.hidden && slideTimer.panel.hidden;
    const now = performance.now();
    if (!presentationTimer.panel.hidden) presentationTimer.update(now);
    if (!slideTimer.panel.hidden) slideTimer.update(now);
  }
  setInterval(update, 250);
  return { slide: slideTimer, update };
}

async function toggleFullscreen() {
  try {
    if (document.fullscreenElement) await document.exitFullscreen();
    else await document.documentElement.requestFullscreen();
  } catch {
    status.textContent = 'Fullscreen is unavailable in this browser.';
  }
}

previous.addEventListener('click', () => advance(-1));
next.addEventListener('click', () => advance(1));
present.addEventListener('click', openPresentation);
captionControls?.addEventListener('click', async () => {
  try {
    const response = await fetch('state?captions=open', {method: 'POST'});
    if (!response.ok) throw new Error();
  } catch {
    status.textContent = 'Could not open Live Captions in Campfire.';
  }
});
languageSelect?.addEventListener('change', () => {
  publishState('language=' + encodeURIComponent(languageSelect.value), 'Could not switch the audience language.');
});
document.querySelector('#browse').addEventListener('click', openOverview);
document.body.classList.add(presenter ? 'presenter' : 'presentation');
if (presenter) {
  document.querySelector('nav').hidden = !!toolbar;
  if (toolbar) {
    document.body.classList.add('native-toolbar');
    window.addEventListener('slides-toolbar', event => {
      switch (event.detail.action) {
        case 'previous': advance(-1); break;
        case 'next': advance(1); break;
        case 'overview': openOverview(); break;
        case 'language':
          if (availableLanguages?.includes(event.detail.language))
            publishState('language=' + encodeURIComponent(event.detail.language), 'Could not switch the audience language.');
          break;
      }
    });
  }
  document.querySelector('#presenter-panel').hidden = false;
  timers = startTimers();
}
window.addEventListener('hashchange', () => navigate(...addressSlide()));
if (presenter) {
  window.addEventListener('slides-source-cursor', event => {
    const number = event.detail;
    if (!Number.isInteger(number) || number < 1) return;
    sourceCursorRequest = undefined;
    if (!deck) pendingSourceSlide = number;
    else if (number !== current) show(number);
  });
}
window.addEventListener('keydown', event => {
  if (overview.open || event.target === languageSelect || event.altKey || event.ctrlKey || event.metaKey || event.defaultPrevented) return;
  if (event.code === 'Space' && event.target.closest?.('button, a')) return;
  switch (event.key) {
    case 'ArrowRight':
    case 'PageDown':
      advance(1);
      break;
    case ' ':
      advance(event.shiftKey ? -1 : 1);
      break;
    case 'ArrowLeft':
    case 'PageUp':
      advance(-1);
      break;
    case 'Home':
      navigate(1);
      break;
    case 'End':
      navigate(deck?.slides.length ?? 1);
      break;
    case 'o':
    case 'O':
      if (!event.repeat && presenter) openOverview();
      break;
    case 'p':
    case 'P':
      if (!event.repeat && presenter) openPresentation();
      break;
    case 'f':
    case 'F':
      if (!event.repeat) void toggleFullscreen();
      break;
    default:
      return;
  }
  event.preventDefault();
});
if (exportedDeck) {
  loadDeck(JSON.parse(exportedDeck.textContent));
  window.campfireRecordingFrame = async (number, reveal, exact = false) => {
    show(number, reveal);
    if (exact && (current !== number || step !== reveal)) throw new RangeError("Reveal step is outside this slide.");
    await renderStep.ready;
    await document.fonts.ready;
    await Promise.all(Array.from(slide.querySelectorAll('img'), img => img.decode().catch(() => {})));
    return true;
  };
} else {
  show(...addressSlide());
  window.addEventListener('slides-source-changed', event => {
    if (presenter && Number.isInteger(event.detail) && event.detail > 0) {
      sourceCursorRequest = { slide: event.detail };
    }
    void refresh();
  });
  void refresh();
  void refreshPosition().catch(() => {});
}
