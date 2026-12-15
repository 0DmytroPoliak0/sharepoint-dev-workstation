import { Log } from '@microsoft/sp-core-library';
import {
  BaseFieldCustomizer,
  type IFieldCustomizerCellEventParameters
} from '@microsoft/sp-listview-extensibility';

import * as React from 'react';
import * as ReactDOM from 'react-dom';
import { Panel, PanelType } from 'office-ui-fabric-react/lib/Panel';

// strings import not required anymore

/**
 * If your field customizer uses the ClientSideComponentProperties JSON input,
 * it will be deserialized into the BaseExtension.properties object.
 * You can define an interface to describe it.
 */
export interface IPanelOpenerFieldCustomizerProperties {
  panelBaseUrl?: string;
}

const LOG_SOURCE: string = 'PanelOpenerFieldCustomizer';

export default class PanelOpenerFieldCustomizer
  extends BaseFieldCustomizer<IPanelOpenerFieldCustomizerProperties> {

  private _panelHost: HTMLDivElement | null = null;

  private static readonly PANEL_OVERRIDE_STYLE_ID = 'sl-panel-centered-overrides';

  private ensurePanelHost(): HTMLDivElement {
    if (this._panelHost && document.body.contains(this._panelHost)) {
      return this._panelHost;
    }
    const host = document.createElement('div');
    host.setAttribute('data-sl-panel-host', 'true');
    document.body.appendChild(host);
    this._panelHost = host;
    return host;
  }

  /** Reserve ~60px for panel title/header so inner content height is reduced and no scrollbar appears. */
  private static readonly PANEL_HEADER_HEIGHT = 60;

  /** Inject CSS so our centered 75% panel overrides Fabric Panel's default right-anchored layout. */
  private injectPanelOverrideStyles(topOffsetPx: number, bottomGapPx: number): void {
    const id = PanelOpenerFieldCustomizer.PANEL_OVERRIDE_STYLE_ID;
    let el = document.getElementById(id) as HTMLStyleElement | null;
    if (!el) {
      el = document.createElement('style');
      el.id = id;
      el.setAttribute('type', 'text/css');
      document.head.appendChild(el);
    }
    // Height = viewport minus top offset and bottom gap so panel fits without page scrollbar
    const panelHeight = `calc(100vh - ${topOffsetPx}px - ${bottomGapPx}px)`;
    const headerH = PanelOpenerFieldCustomizer.PANEL_HEADER_HEIGHT;
    el.textContent = [
      `.sl-panel-centered.ms-Panel {`,
      `  top: ${topOffsetPx}px !important;`,
      `  left: 0 !important;`,
      `  right: 0 !important;`,
      `  bottom: auto !important;`,
      `  height: ${panelHeight} !important;`,
      `}`,
      `.sl-panel-centered .ms-Panel-main {`,
      `  left: 50% !important;`,
      `  right: auto !important;`,
      `  transform: translateX(-50%) !important;`,
      `  width: calc(100vw - 120px) !important;`,
      `  max-width: calc(100vw - 120px) !important;`,
      `  min-width: 280px !important;`,
      `  top: 0 !important;`,
      `  bottom: 0 !important;`,
      `  height: 100% !important;`,
      `}`,
      `.sl-panel-centered .ms-Panel-contentInner {`,
      `  height: calc(100% - ${headerH}px) !important;`,
      `}`,
      `.sl-panel-centered .ms-Panel-scrollableContent {`,
      `  height: 100% !important;`,
      `}`,
      `.sl-panel-centered .ms-Panel-contentInner .ms-Panel-scrollableContent .ms-Panel-content {`,
      `  height: calc(100% - 60px) !important;`,
      `}`
    ].join('\n');
  }

  /** Origin we accept postMessage from to close the panel (Power Apps). */
  private static readonly POWERAPPS_ORIGIN = 'https://apps.powerapps.com';

  /** Message type we listen for: send { type: "ClosePanel" } or "ClosePanel" from Power App (e.g. via PCF). */
  private static readonly CLOSE_PANEL_MESSAGE_TYPE = 'ClosePanel';

  private static isCloseMessage(data: unknown): boolean {
    if (data === PanelOpenerFieldCustomizer.CLOSE_PANEL_MESSAGE_TYPE) return true;
    return typeof data === 'object' && data !== null && (data as { type?: string }).type === PanelOpenerFieldCustomizer.CLOSE_PANEL_MESSAGE_TYPE;
  }

  private openPanel(url: string, headerText: string): void {
    const host = this.ensurePanelHost();
    const handlePowerAppMessage = (event: MessageEvent): void => {
      if (event.origin !== PanelOpenerFieldCustomizer.POWERAPPS_ORIGIN) return;
      if (!PanelOpenerFieldCustomizer.isCloseMessage(event.data)) return;
      window.removeEventListener('message', handlePowerAppMessage);
      if (host) ReactDOM.unmountComponentAtNode(host);
    };
    window.addEventListener('message', handlePowerAppMessage);

    const onDismiss = () => {
      window.removeEventListener('message', handlePowerAppMessage);
      if (host) {
        ReactDOM.unmountComponentAtNode(host);
      }
    };

    // Sit below SharePoint suite bar + command bar; increase if your header is taller
    const TOP_OFFSET = 188;
    // Gap at bottom so panel fits in viewport without page scrollbar
    const BOTTOM_GAP = 24;

    this.injectPanelOverrideStyles(TOP_OFFSET, BOTTOM_GAP);

    const iframeEl = React.createElement('iframe', {
      title: headerText,
      src: url,
      style: { width: '100%', height: '100%', border: 'none' }
    } as React.DetailedHTMLProps<React.IframeHTMLAttributes<HTMLIFrameElement>, HTMLIFrameElement>);

    const panelHeight = `calc(100vh - ${TOP_OFFSET}px - ${BOTTOM_GAP}px)`;
    const panelStyles: any = {
      root: { top: TOP_OFFSET },
      overlay: {
        top: TOP_OFFSET,
        height: panelHeight
      },
      main: {
        right: 'auto',
        left: '50%',
        transform: 'translateX(-50%)',
        width: 'calc(100vw - 120px)',
        maxWidth: 'calc(100vw - 120px)',
        minWidth: '280px',
        height: panelHeight
      },
      content: { height: '100%' },
      contentInner: { height: '100%', padding: 0 },
      scrollableContent: { height: '100%' }
    };

    const panelEl = React.createElement(
      Panel,
      {
        isOpen: true,
        onDismiss,
        isLightDismiss: true,
        headerText,
        type: PanelType.custom,
        styles: panelStyles,
        isBlocking: false,
        closeButtonAriaLabel: 'Close',
        className: 'sl-panel-centered'
      },
      iframeEl
    );

    ReactDOM.render(panelEl, host);
  }


  public onInit(): Promise<void> {
    Log.info(LOG_SOURCE, `Activated with properties: ${JSON.stringify(this.properties)}`);
    return Promise.resolve();
  }

  public onRenderCell(event: IFieldCustomizerCellEventParameters): void {
    // Choose display text:
    // - If it's a library item: show Name (FileLeafRef) for file/folder/document set
    // - If it's a list item: show Title
    const getVal = (name: string): any => {
      try {
        // IListItemAccessor exposes getValueByName in SPFx listview extensibility
        // Fallback to indexer if needed
        const li: any = (event as any).listItem;
        if (!li) return undefined;
        if (typeof li.getValueByName === 'function') {
          return li.getValueByName(name);
        }
        return li[name];
      } catch {
        return undefined;
      }
    };

    const fileLeafRef = getVal('FileLeafRef'); // present in libraries
    const title = getVal('Title');
    const id = getVal('ID') ?? getVal('Id');

    let displayText: string = '';
    if (fileLeafRef !== undefined && fileLeafRef !== null && `${fileLeafRef}` !== '') {
      // Library item (file/folder/doc set)
      displayText = String(fileLeafRef);
    } else if (title !== undefined && title !== null && `${title}` !== '') {
      // Regular list item
      displayText = String(title);
    } else {
      // Fallback to Title if available in raw, avoid odd formatting like "1_000"
      const raw = (event as any)?.listItem?._values || {};
      const fallback = raw['Title'] ?? raw['FileLeafRef'] ?? event.fieldValue;
      displayText = fallback !== undefined && fallback !== null ? String(fallback) : '';
    }

    // Build panel URL (hardcoded for now)
    const baseUrl = 'https://apps.powerapps.com/play/e/default-93ee0e60-c85e-55c7-a78c-bf1df0de0908/a/5db04454-293c-5b85-8884-b616a01f8b54?tenantId=3bdfc0e1-fd9e-4d5c-a3d8-26dd44f7132';
    const buildUrl = (base: string, query: Record<string, string | number | boolean>) => {
      if (!base) return '#';
      const hasQuery = base.indexOf('?') >= 0;
      const usp = new URLSearchParams();
      Object.keys(query).forEach(k => {
        const v = query[k];
        if (v !== undefined && v !== null) usp.set(k, String(v));
      });
      return base + (hasQuery ? '&' : '?') + usp.toString();
    };
    const targetUrl = buildUrl(baseUrl, { DSTID: id });

    const a = document.createElement('a');
    a.className = 'ms-Link';
    a.href = '#';
    a.textContent = displayText;
    a.style.cursor = 'pointer';
    a.onclick = (e) => {
      e.preventDefault();
      if (!baseUrl) {
        Log.warn(LOG_SOURCE, 'panelBaseUrl property is empty.');
        return;
      }
      this.openPanel(targetUrl, displayText || 'Details');
    };

    event.domElement.innerHTML = '';
    event.domElement.appendChild(a);
  }

  public onDisposeCell(event: IFieldCustomizerCellEventParameters): void {
    super.onDisposeCell(event);
  }
}
