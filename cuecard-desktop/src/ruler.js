/**
 * The margins of a reader, as the phone sets them: an outline of where the
 * script or the card goes, with a handle on each edge to drag. It covers the
 * reader, so nothing under it scrolls or turns meanwhile, and Done at the top
 * right puts it away.
 *
 * The left and right margins are one, so the words stay centred in the window
 * and on a teleprompter's glass. The top and bottom each have their own, kept
 * as shares of the height, to mean the same at any window size.
 */

import { t } from './i18n.js';
import { trackClick } from './tauri.js';

export const EDGES = ['top', 'bottom', 'left', 'right'];

/** How far one arrow key moves an edge. */
const STEP = 12;

/**
 * Where the words go inside the margins. `bounds` is all the room there is,
 * `minimum` the least the margins leave. Margins too big for this window are
 * held to what it has room for, the bottom one giving way first.
 */
export function readerArea({ bounds, minimum, side, topShare, bottomShare }) {
  const least = { width: Math.min(minimum.width, bounds.width), height: Math.min(minimum.height, bounds.height) };
  const area = { bounds, minimum: least, side: 0, top: 0, bottom: 0 };
  setSide(area, side);
  setTop(area, topShare * bounds.height);
  setBottom(area, bottomShare * bounds.height);
  return area;
}

function setSide(area, value) {
  area.side = Math.min(Math.max(value, 0), Math.max((area.bounds.width - area.minimum.width) / 2, 0));
}

function setTop(area, value) {
  area.top = Math.min(Math.max(value, 0), Math.max(area.bounds.height - area.minimum.height - area.bottom, 0));
}

function setBottom(area, value) {
  area.bottom = Math.min(Math.max(value, 0), Math.max(area.bounds.height - area.minimum.height - area.top, 0));
}

/** The words' room, inside the margins. */
export function areaRect(area) {
  const { bounds, side, top, bottom } = area;
  return {
    x: bounds.x + side,
    y: bounds.y + top,
    width: Math.max(bounds.width - 2 * side, 0),
    height: Math.max(bounds.height - top - bottom, 0),
  };
}

/** The top and bottom margins as they're saved. */
export const topShare = (area) => (area.bounds.height > 0 ? area.top / area.bounds.height : 0);
export const bottomShare = (area) => (area.bounds.height > 0 ? area.bottom / area.bounds.height : 0);

/** With one edge dragged across or down by `distance`. It stops at the edge of
 *  the room there is, and short of the edge across from it. */
export function moving(area, edge, distance) {
  const next = { ...area };
  if (edge === 'top') setTop(next, area.top + distance);
  else if (edge === 'bottom') setBottom(next, area.bottom - distance);
  else if (edge === 'left') setSide(next, area.side + distance);
  else setSide(next, area.side - distance);
  return next;
}

const EDGE_NAMES = { top: t('Top Margin'), bottom: t('Bottom Margin'), left: t('Left and Right Margins'), right: t('Left and Right Margins') };

/**
 * The ruler, over `host`.
 *
 * @param area The margins as they're saved, for the room there is now.
 * @param origin Where the area's room starts within `host`.
 * @param onDrag An edge is being dragged: the reader lays out with `area`, or
 *   as saved again with null.
 * @param onChange An edge was let go of: keep its margin.
 * @param onDone Done was clicked, or Esc pressed.
 */
export function createRuler(host, { area, origin = () => ({ x: 0, y: 0 }), onDrag, onChange, onDone, screen }) {
  const layer = document.createElement('div');
  layer.className = 'margins-ruler';
  layer.innerHTML = `
    <div class="margins-outline"></div>
    ${EDGES.map((edge) => `
      <button class="margins-handle is-${edge}" data-edge="${edge}" aria-label="${EDGE_NAMES[edge]}"
        title="Drag to set the ${EDGE_NAMES[edge].toLowerCase()}"><span></span></button>`).join('')}
    <button class="margins-done" data-role="done">${t('Done')}</button>`;
  host.appendChild(layer);

  const outline = layer.querySelector('.margins-outline');
  let dragged = null;

  function render() {
    const rect = areaRect(dragged || area());
    const at = origin();
    const x = at.x + rect.x;
    const y = at.y + rect.y;
    Object.assign(outline.style, { left: `${x}px`, top: `${y}px`, width: `${rect.width}px`, height: `${rect.height}px` });
    const centers = {
      top: [x + rect.width / 2, y],
      bottom: [x + rect.width / 2, y + rect.height],
      left: [x, y + rect.height / 2],
      right: [x + rect.width, y + rect.height / 2],
    };
    layer.querySelectorAll('[data-edge]').forEach((handle) => {
      const [cx, cy] = centers[handle.dataset.edge];
      handle.style.left = `${cx}px`;
      handle.style.top = `${cy}px`;
    });
  }

  layer.querySelectorAll('[data-edge]').forEach((handle) => {
    const edge = handle.dataset.edge;
    const across = edge === 'top' || edge === 'bottom';
    let start = null;

    handle.addEventListener('pointerdown', (event) => {
      if (event.button !== 0) return;
      event.preventDefault();
      handle.setPointerCapture(event.pointerId);
      start = { x: event.clientX, y: event.clientY, area: area() };
      layer.classList.add('is-dragging');
    });
    handle.addEventListener('pointermove', (event) => {
      if (!start) return;
      const distance = across ? event.clientY - start.y : event.clientX - start.x;
      dragged = moving(start.area, edge, distance);
      onDrag?.(dragged);
      render();
    });
    const end = () => {
      if (!start) return;
      start = null;
      layer.classList.remove('is-dragging');
      const result = dragged;
      dragged = null;
      onDrag?.(null);
      if (result) {
        trackClick(`${screen}_margin_${edge}`, screen);
        onChange?.(result, edge);
      }
      render();
    };
    handle.addEventListener('pointerup', end);
    handle.addEventListener('pointercancel', end);

    // The arrow keys move an edge outward or in, a step at a time.
    handle.addEventListener('keydown', (event) => {
      const keys = across ? ['ArrowUp', 'ArrowDown'] : ['ArrowLeft', 'ArrowRight'];
      if (!keys.includes(event.key)) return;
      event.preventDefault();
      event.stopPropagation();
      const by = event.key === keys[0] ? -STEP : STEP;
      onChange?.(moving(area(), edge, by), edge);
      render();
    });
  });

  layer.querySelector('[data-role="done"]').addEventListener('click', () => onDone?.());

  // Esc puts it away before anything under it hears the key.
  const onKey = (event) => {
    if (event.key !== 'Escape' || document.querySelector('.alert-layer, .sheet-layer, .menu-layer')) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    onDone?.();
  };
  window.addEventListener('keydown', onKey, true);

  render();
  requestAnimationFrame(() => layer.classList.add('is-in'));

  return {
    render,
    remove() {
      window.removeEventListener('keydown', onKey, true);
      layer.remove();
    },
  };
}
