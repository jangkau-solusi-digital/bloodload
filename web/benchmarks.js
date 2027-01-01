const LABELS = { bloodload: 'Bloodload', hey: 'hey', vegeta: 'Vegeta', k6: 'k6' };
const NOTES = {
  seconds: 'The light line on each bar spans the fastest and slowest trial.',
  cpu_seconds: 'CPU time adds up every core a tool kept busy. Lower leaves more of the machine for your service.',
};

const charts = document.querySelector('#benchmark-charts');
const rows = document.querySelector('#benchmark-rows');
const tooltip = document.querySelector('#tooltip');

function median(values) {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.floor(sorted.length / 2)];
}

function formatTime(seconds) {
  return seconds < 0.1 ? `${(seconds * 1000).toFixed(1)} ms` : `${seconds.toFixed(2)} s`;
}

function element(tag, className, content = '') {
  const node = document.createElement(tag);
  node.className = className;
  node.textContent = content;
  return node;
}

function summarize(workload, measure) {
  return Object.entries(workload.tools).map(([tool, result]) => {
    const values = result.trials.map((trial) => trial[measure]);
    return { tool, values, median: median(values), low: Math.min(...values), high: Math.max(...values) };
  });
}

function drawBar(result, longest) {
  const row = element('li', result.tool === 'bloodload' ? 'bar own' : 'bar');
  row.tabIndex = 0;
  const track = element('div', 'track');
  const fill = element('div', 'fill');
  fill.style.width = `${(100 * result.median) / longest}%`;
  const range = element('div', 'range');
  range.style.left = `${(100 * result.low) / longest}%`;
  range.style.width = `${(100 * (result.high - result.low)) / longest}%`;
  track.append(fill, range);
  row.append(element('span', 'tool', LABELS[result.tool]), track, element('span', 'value', formatTime(result.median)));
  const detail = `${LABELS[result.tool]}: ${result.values.map(formatTime).join(', ')}`;
  row.setAttribute('aria-label', `${LABELS[result.tool]}, median ${formatTime(result.median)}`);
  row.addEventListener('pointermove', (event) => showTooltip(detail, event.clientX, event.clientY));
  row.addEventListener('focus', () => {
    const box = row.getBoundingClientRect();
    showTooltip(detail, box.left, box.bottom);
  });
  row.addEventListener('pointerleave', hideTooltip);
  row.addEventListener('blur', hideTooltip);
  return row;
}

function showTooltip(content, x, y) {
  tooltip.textContent = content;
  tooltip.hidden = false;
  tooltip.style.left = `${Math.max(8, Math.min(x + 12, innerWidth - tooltip.offsetWidth - 8))}px`;
  tooltip.style.top = `${y + 16}px`;
}

function hideTooltip() {
  tooltip.hidden = true;
}

function render(report, measure) {
  const timed = report.workloads.filter((workload) => workload.rate === 0);
  charts.replaceChildren(...timed.map((workload) => {
    const results = summarize(workload, measure);
    const longest = Math.max(...results.map((result) => result.high));
    const chart = element('figure', 'chart');
    const bars = element('ul', 'bars');
    bars.append(...results.map((result) => drawBar(result, longest)));
    chart.append(element('figcaption', '', workload.title), bars);
    return chart;
  }));
  rows.replaceChildren(...timed.map((workload) => {
    const row = document.createElement('tr');
    const title = element('th', '', workload.title);
    title.scope = 'row';
    row.append(title, ...summarize(workload, measure).map((result) => element('td', '', formatTime(result.median))));
    return row;
  }));
  document.querySelector('#benchmark-note').textContent = NOTES[measure];
  for (const button of document.querySelectorAll('[data-measure]')) {
    button.setAttribute('aria-pressed', String(button.dataset.measure === measure));
  }
}

async function main() {
  const method = document.querySelector('#benchmark-method');
  const response = await fetch('measurements.json');
  if (!response.ok) {
    method.textContent = 'The measurements could not be loaded. Use the link below to read them.';
    return;
  }
  const report = await response.json();
  method.textContent = `Median of ${report.trials} trials on one machine with an ${report.cpu.replace(/ with .*/, '')}. Shorter is better.`;
  for (const button of document.querySelectorAll('[data-measure]')) {
    button.addEventListener('click', () => render(report, button.dataset.measure));
  }
  render(report, 'seconds');
}

main();
