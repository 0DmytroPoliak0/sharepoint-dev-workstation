import { Log } from '@microsoft/sp-core-library';
import {
  BaseApplicationCustomizer,
  PlaceholderContent,
  PlaceholderName
} from '@microsoft/sp-application-base';
import * as React from 'react';
import * as ReactDom from 'react-dom';
import { AppFooter } from './components/AppFooter';
import { SPHttpClient, SPHttpClientResponse } from '@microsoft/sp-http';
import type { FooterData } from './components/AppFooter';
import * as strings from 'PulseFooterApplicationCustomizerStrings';

const LOG_SOURCE: string = 'PulseFooterApplicationCustomizer';

export interface IPulseFooterApplicationCustomizerProperties {
  logoImageUrl?: string;
  dataJsonUrl?: string;
  editorsGroupName?: string;
}

export default class PulseFooterApplicationCustomizer
  extends BaseApplicationCustomizer<IPulseFooterApplicationCustomizerProperties> {

  private bottomPlaceholder: PlaceholderContent | undefined;
  private containerEl: HTMLDivElement | undefined;
  private _data: FooterData | undefined;
  private _canEdit: boolean = false;
  private _observer: MutationObserver | undefined;

  public onInit(): Promise<void> {
    Log.info(LOG_SOURCE, `Initialized ${strings.Title}`);

    // Try to attach into OOTB footer and observe for SPA navigations
    this.injectNeutralizeOobFooterStyles();
    this.attachIntoOobFooter();
    this.observeForFooter();
    // Load data and permissions then render
    Promise.all([this.loadData(), this.resolveCanEdit()])
      .then(() => this.renderApp())
      .catch(() => this.renderApp());
    return Promise.resolve();
  }

  private ensurePlaceholder = (): void => {
    if (!this.bottomPlaceholder) {
      this.bottomPlaceholder = this.context.placeholderProvider.tryCreateContent(
        PlaceholderName.Bottom,
        { onDispose: this._onPlaceholderDispose }
      );
    }
    if (this.bottomPlaceholder && !this.containerEl) {
      this.containerEl = document.createElement('div');
      this.containerEl.setAttribute('data-app-footer', 'true');
      this.bottomPlaceholder.domElement.appendChild(this.containerEl);
      this.renderApp();
    }
  };

  private _onPlaceholderDispose = (): void => {
    if (this.containerEl) {
      ReactDom.unmountComponentAtNode(this.containerEl);
      this.containerEl = undefined;
    }
    if (this._observer) {
      this._observer.disconnect();
      this._observer = undefined;
    }
  };

  private renderApp(): void {
    if (!this.containerEl) return;
    ReactDom.render(
      React.createElement(AppFooter, {
        data: this._data,
        logoUrl: this.properties.logoImageUrl || 'https://example.sharepoint.com/sites/sample-6a32ecd0/SiteAssets/PulseLogos/Pulse-footer-logo.png',
        canEdit: this._canEdit,
        onSave: (d) => this.saveData(d)
      }),
      this.containerEl
    );
  }

  private async loadData(): Promise<void> {
    const url = this.properties.dataJsonUrl;
    if (!url) return;
    try {
      const resp: SPHttpClientResponse = await this.context.spHttpClient.get(
        url,
        SPHttpClient.configurations.v1
      );
      if (!resp.ok) return;
      const json = await resp.json();
      if (json && Array.isArray(json.sections)) {
        this._data = json as FooterData;
      }
    } catch {
      // ignore
    }
  }

  private async resolveCanEdit(): Promise<void> {
    const groupName = this.properties.editorsGroupName?.trim() || 'Fraserhealth Owners';
    try {
      const me: SPHttpClientResponse = await this.context.spHttpClient.get(
        `${this.context.pageContext.web.absoluteUrl}/_api/web/currentUser?$expand=Groups`,
        SPHttpClient.configurations.v1
      );
      if (!me.ok) { this._canEdit = false; return; }
      const json = await me.json();
      const groups: Array<{ Title: string }> = (json.Groups || []) as Array<{ Title: string }>;
      this._canEdit = groups.some(g => (g.Title || '').toLowerCase() === groupName.toLowerCase());
    } catch {
      this._canEdit = false;
    }
  }

  private getOobFooterContainer(): HTMLElement | null {
    const simple = document.querySelector<HTMLElement>('[data-automationid="SimpleFooter"]');
    if (simple) return simple;
    const wrapper = document.querySelector<HTMLElement>('div[id^="vpc_Page.SiteFooter.internal"]');
    if (wrapper) return wrapper;
    return null;
  }

  private attachIntoOobFooter(): void {
    const container = this.getOobFooterContainer();
    if (!container) return;
    // Ensure our host is present
    if (!this.containerEl || !container.contains(this.containerEl)) {
      this.containerEl = document.createElement('div');
      this.containerEl.setAttribute('data-app-footer', 'true');
      container.appendChild(this.containerEl);
    }
    // Remove any siblings that aren't our host to avoid extra white space
    Array.from(container.children).forEach((child) => {
      if (!(child as HTMLElement).hasAttribute('data-app-footer')) {
        (child as HTMLElement).style.display = 'none';
      }
    });
    this.renderApp();
  }

  private observeForFooter(): void {
    if (this._observer) return;
    this._observer = new MutationObserver(() => {
      this.attachIntoOobFooter();
    });
    this._observer.observe(document.body, { childList: true, subtree: true });
  }

  private injectNeutralizeOobFooterStyles(): void {
    if (document.querySelector('style[data-sl-footer-neutralize]')) return;
    const s = document.createElement('style');
    s.setAttribute('data-sl-footer-neutralize', 'true');
    s.textContent = `
      /* Neutralize OOTB footer visuals but keep our host visible */
      footer[class*="p_"], footer[class^="p_"] {
        background: transparent !important;
        border: 0 !important;
        padding: 0 !important;
        margin: 0 !important;
        min-height: 0 !important;
      }
      [data-automationid="SimpleFooter"] {
        background: transparent !important;
        padding: 0 !important;
        margin: 0 !important;
        min-height: 0 !important;
        line-height: normal !important;
        gap: 0 !important;
      }
      /* Hide any default children except our injected host to eliminate residual space */
      [data-automationid="SimpleFooter"] > :not([data-app-footer]) { display: none !important; }
    `;
    document.head.appendChild(s);
  }

  private async saveData(data: FooterData): Promise<void> {
    const url = this.properties.dataJsonUrl;
    if (!url) return;
    try {
      const sr = url.startsWith('/') ? url : new URL(url, this.context.pageContext.web.absoluteUrl).pathname;
      const webUrl = this.context.pageContext.web.absoluteUrl;
      const putUrl = `${webUrl}/_api/web/GetFileByServerRelativePath(decodedurl='${encodeURIComponent(sr)}')/$value`;
      let resp = await this.context.spHttpClient.fetch(
        putUrl,
        SPHttpClient.configurations.v1,
        {
          method: 'PUT',
          headers: { 'content-type': 'application/json; charset=utf-8', 'IF-MATCH': '*' },
          body: JSON.stringify(data, null, 2)
        }
      );
      if (resp.status === 404) {
        const lastSlash = sr.lastIndexOf('/');
        const folder = sr.substring(0, lastSlash);
        const fileName = sr.substring(lastSlash + 1);
        const addUrl = `${webUrl}/_api/web/GetFolderByServerRelativePath(decodedurl='${encodeURIComponent(folder)}')/Files/add(url='${encodeURIComponent(fileName)}',overwrite=true)`;
        resp = await this.context.spHttpClient.fetch(
          addUrl,
          SPHttpClient.configurations.v1,
          {
            method: 'POST',
            headers: { 'content-type': 'application/json; charset=utf-8' },
            body: JSON.stringify(data, null, 2)
          }
        );
      }
      if (!resp.ok) throw new Error(`Save failed ${resp.status}`);
      // reload data and re-render
      await this.loadData();
      this.renderApp();
    } catch {
      // ignore for now; caller UI can remain in edit
    }
  }

}
