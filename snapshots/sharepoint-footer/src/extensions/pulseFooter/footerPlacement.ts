// These are SharePoint host DOM conventions, not a public extension point.
// Keep them isolated here and fail closed instead of pinning or reparenting the page.
const CANVAS = '#spPageCanvasContent';
const NATIVE = 'footer[data-automationid="SimpleFooter"], footer [data-automationid="SimpleFooter"]';
const OUT_OF_FLOW = /^(fixed|sticky|absolute)$/;
const SCROLLABLE = /^(auto|scroll|overlay)$/;
const CLIPPED = /^(hidden|clip)$/;
const PIXEL_TOLERANCE = 2;
export const FOOTER_PROBE = 'data-pulse-footer-probe';

export interface FooterPlacement {
  host: HTMLElement;
  kind: 'native' | 'canvas';
}

function visible(element: HTMLElement, view: Window): boolean {
  for (let node: HTMLElement | null = element; node; node = node.parentElement) {
    const style = view.getComputedStyle(node);
    // SharePoint can temporarily mark the underlying page aria-hidden when a
    // dialog opens. That does not remove it from layout or justify remounting.
    if (node.hidden || style.display === 'none' || style.visibility === 'hidden' ||
      style.visibility === 'collapse') return false;
  }
  return true;
}

// A scroll owner can itself be fixed (the SharePoint shell). Its children must
// still participate in its scroll flow, with no intervening pinning or clipping.
function insideFlow(element: HTMLElement, boundary: HTMLElement, view: Window): boolean {
  for (let node: HTMLElement | null = element; node && node !== boundary; node = node.parentElement) {
    const style = view.getComputedStyle(node);
    if (OUT_OF_FLOW.test(style.position) || SCROLLABLE.test(style.overflowY)) return false;
    if (CLIPPED.test(style.overflowY) &&
      ((style.maxHeight && style.maxHeight !== 'none') || node.scrollHeight > node.clientHeight + 1)) return false;
  }
  return boundary.contains(element);
}

function acceptsFlowChild(host: HTMLElement, view: Window): boolean {
  const style = view.getComputedStyle(host);
  return /^(block|flow-root)$/.test(style.display) ||
    (style.display === 'flex' && style.flexDirection === 'column');
}

function visualBottom(element: HTMLElement, view: Window): number {
  const rect = element.getBoundingClientRect();
  if (view.getComputedStyle(element).overflowY !== 'visible') return rect.bottom;
  return Math.max(rect.bottom, rect.top + element.clientTop + element.scrollHeight);
}

function contentBottom(canvas: HTMLElement, boundary: HTMLElement, view: Window, own?: HTMLElement): number {
  let end = visualBottom(canvas, view);
  for (let node: HTMLElement | null = canvas; node && node !== boundary; node = node.parentElement) {
    for (let sibling = node.nextElementSibling; sibling; sibling = sibling.nextElementSibling) {
      if (sibling === own || (own && sibling.contains(own)) || sibling.namespaceURI !== 'http://www.w3.org/1999/xhtml') continue;
      const element = sibling as HTMLElement;
      // Empty extension slots and layout markers have a coordinate but no
      // visible content. Do not mistake them for content below a native footer.
      if (element.getBoundingClientRect().height === 0 && element.scrollHeight === 0) continue;
      const position = view.getComputedStyle(element).position;
      if (position !== 'fixed' && position !== 'sticky' && visible(element, view)) {
        end = Math.max(end, visualBottom(element, view));
      }
    }
  }
  return end;
}

function scrollBottom(doc: Document, view: Window, boundary: HTMLElement): number | undefined {
  const nested = boundary !== doc.body;
  const owner = nested ? boundary : (doc.scrollingElement || doc.documentElement);
  // On a short page, unused viewport space is not page content.
  if (owner.scrollHeight <= owner.clientHeight + PIXEL_TOLERANCE) return undefined;
  const padding = parseFloat(view.getComputedStyle(owner).paddingBottom) || 0;
  const viewportTop = nested ? owner.getBoundingClientRect().top + owner.clientTop : 0;
  return viewportTop + owner.scrollHeight - owner.scrollTop - padding;
}

function findCanvasHost(
  doc: Document, view: Window, canvas: HTMLElement, boundary: HTMLElement, outerHost: HTMLElement, owned?: HTMLElement
): HTMLElement | undefined {
  const candidates: HTMLElement[] = [];
  for (let host = canvas.parentElement; host; host = host.parentElement) {
    if (acceptsFlowChild(host, view)) candidates.push(host);
    if (host === outerHost) break;
  }
  const bottom = contentBottom(canvas, boundary, view, owned);
  const scrollEnd = scrollBottom(doc, view, boundary);
  if (owned?.parentElement && candidates.indexOf(owned.parentElement) >= 0 && owned.parentElement.lastElementChild === owned) {
    const rect = owned.getBoundingClientRect();
    if (rect.top >= bottom - PIXEL_TOLERANCE &&
      (scrollEnd === undefined || rect.bottom >= scrollEnd - PIXEL_TOLERANCE)) return owned.parentElement;
  }

  // A viewport-height wrapper can occupy far less space than its visible
  // overflowing canvas. Test each actual insertion point with a zero-height,
  // invisible node; never show a footer based on DOM order alone.
  owned?.remove();
  const withoutFooter = contentBottom(canvas, boundary, view);
  const end = Math.max(withoutFooter, scrollBottom(doc, view, boundary) ?? withoutFooter);
  const probe = doc.createElement('div');
  probe.setAttribute(FOOTER_PROBE, '');
  probe.setAttribute('aria-hidden', 'true');
  probe.style.cssText = 'display:block;visibility:hidden;pointer-events:none;flex:0 0 auto;width:100%;height:0;margin:0;padding:0;border:0';
  for (const host of candidates.reverse()) {
    host.appendChild(probe);
    try {
      if (probe.getBoundingClientRect().top >= end - PIXEL_TOLERANCE) return host;
    } finally {
      probe.remove();
    }
  }
  return undefined;
}

export function findFooterPlacement(doc: Document, view: Window, owned?: HTMLElement): FooterPlacement | undefined {
  const canvases = Array.from(doc.querySelectorAll<HTMLElement>(CANVAS)).filter(node => visible(node, view));
  if (canvases.length !== 1) return undefined;
  const canvas = canvases[0];
  const root = doc.documentElement;
  const body = doc.body;
  if (!body || !body.contains(canvas) || SCROLLABLE.test(view.getComputedStyle(canvas).overflowY)) return undefined;

  let scrollOwner: HTMLElement | null = canvas.parentElement;
  while (scrollOwner && scrollOwner !== body && !SCROLLABLE.test(view.getComputedStyle(scrollOwner).overflowY)) {
    scrollOwner = scrollOwner.parentElement;
  }

  let boundary: HTMLElement;
  let fallback: HTMLElement | null;
  if (scrollOwner && scrollOwner !== body) {
    boundary = scrollOwner;
    fallback = scrollOwner;
  } else {
    // Never append to body or the app chrome. For document scrolling, insert
    // only into an identifiable content container surrounding the canvas.
    if ([root, body].some(node => CLIPPED.test(view.getComputedStyle(node).overflowY))) return undefined;
    boundary = body;
    fallback = canvas.closest<HTMLElement>('main, [role="main"], #spPageChromeAppDiv');
    if (fallback === canvas || (fallback && !insideFlow(fallback, body, view))) return undefined;
  }
  if (!insideFlow(canvas, boundary, view)) return undefined;

  const nativeHosts = Array.from(doc.querySelectorAll<HTMLElement>(NATIVE)).filter(host => visible(host, view));
  if (nativeHosts.length === 1) {
    const host = nativeHosts[0];
    const footer = host.closest('footer');
    if (footer && (canvas.compareDocumentPosition(footer) & 4) &&
      !canvas.contains(footer) && !footer.contains(canvas) && insideFlow(host, boundary, view)) {
      const rect = footer.getBoundingClientRect();
      const end = scrollBottom(doc, view, boundary);
      if (rect.top >= contentBottom(canvas, boundary, view, footer) - PIXEL_TOLERANCE &&
        (end === undefined || rect.bottom >= end - PIXEL_TOLERANCE)) return { host, kind: 'native' };
    }
    // A visible but unsafe native footer is better left alone than duplicated.
    return undefined;
  }
  if (nativeHosts.length > 1 || !fallback) return undefined;
  const host = findCanvasHost(doc, view, canvas, boundary, fallback, owned);
  return host ? { host, kind: 'canvas' } : undefined;
}
