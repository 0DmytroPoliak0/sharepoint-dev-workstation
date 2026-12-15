import { Log } from '@microsoft/sp-core-library';
import { BaseApplicationCustomizer } from '@microsoft/sp-application-base';
import * as React from 'react';
import * as ReactDom from 'react-dom';
import { AppFooter } from './components/AppFooter';
import { SPHttpClient, SPHttpClientResponse } from '@microsoft/sp-http';
import type { FooterData } from './components/AppFooter';
import { assertFooterData, cloneFooterData } from './components/footerData';
import * as strings from 'PulseFooterApplicationCustomizerStrings';
import { SPPermission } from '@microsoft/sp-page-context';
import { findFooterPlacement, FOOTER_PROBE } from './footerPlacement';

const LOG_SOURCE: string = 'PulseFooterApplicationCustomizer';
const HOST_SELECTOR = '[data-pulse-footer-placement]';
const NATIVE_OWNER = '[data-automationid="SimpleFooter"]:has(>[data-pulse-footer-placement="native"])';

export interface IPulseFooterApplicationCustomizerProperties {
  footerSiteUrl?: string;
  logoImageUrl?: string;
  dataJsonUrl?: string;
}

export default class PulseFooterApplicationCustomizer
  extends BaseApplicationCustomizer<IPulseFooterApplicationCustomizerProperties> {

  private containerEl: HTMLDivElement | undefined;
  private _data: FooterData | undefined;
  private _loadError: string = '';
  private _canEdit: boolean = false;
  private _footerDisposed: boolean = false;
  private _observer: MutationObserver | undefined;
  private _layoutObserver: ResizeObserver | undefined;
  private _observedLayout: HTMLElement[] = [];
  private _frame: number | undefined;
  private _nativeStyle: HTMLStyleElement | undefined;
  private _mountedPageKey: string = '';
  private _loadPromise: Promise<void> | undefined;
  private _eventsRegistered: boolean = false;

  public onInit(): Promise<void> {
    Log.info(LOG_SOURCE, `Initialized ${strings.Title}`);

    try {
      this.getFooterAssetUrl(
        this.properties.dataJsonUrl,
        'SiteAssets/footer.json'
      );

      this.getFooterAssetUrl(
        this.properties.logoImageUrl,
        'SiteAssets/PulseLogos/Pulse-footer-logo.png'
      );
    } catch (error) {
      Log.error(
        LOG_SOURCE,
        error instanceof Error
          ? error
          : new Error('Invalid central footer configuration.')
      );

      return Promise.resolve();
    }

    this.context.placeholderProvider.changedEvent.add(this, this._syncPlacement);
    this.context.application.navigatedEvent.add(this, this._syncPlacement);
    window.addEventListener('resize', this._schedulePlacement);
    this._eventsRegistered = true;
    if (document.body) {
      this._observer = new MutationObserver(records => {
        for (const record of records) {
          if (this.containerEl?.contains(record.target)) continue;
          if (record.type === 'childList' && Array.from(record.addedNodes).concat(Array.from(record.removedNodes))
            .every(node => node instanceof Element && node.hasAttribute(FOOTER_PROBE))) continue;
          if (record.type === 'attributes' && !this.containerEl?.parentElement?.contains(record.target) &&
            !(this.containerEl && record.target.contains(this.containerEl)) &&
            !(record.target instanceof Element && record.target.closest('footer, #spPageCanvasContent'))) continue;
          this._schedulePlacement();
          break;
        }
      });
      this._observer.observe(document.body, {
        childList: true, subtree: true, attributes: true, attributeFilter: ['hidden']
      });
    }
    if (typeof ResizeObserver !== 'undefined') this._layoutObserver = new ResizeObserver(this._schedulePlacement);
    this._syncPlacement();
    return Promise.resolve();
  }

  protected onDispose(): void {
    this._footerDisposed = true;
    if (this._eventsRegistered) {
      this.context.placeholderProvider.changedEvent.remove(this, this._syncPlacement);
      this.context.application.navigatedEvent.remove(this, this._syncPlacement);
      window.removeEventListener('resize', this._schedulePlacement);
      this._eventsRegistered = false;
    }
    this._observer?.disconnect();
    this._watchLayout(null);
    if (this._frame !== undefined) window.cancelAnimationFrame(this._frame);
    this._unmountFooter();

    super.onDispose();
  }

  private getFooterSiteUrl(): string {
    const configuredUrl = this.properties.footerSiteUrl?.trim();

    if (!configuredUrl) {
        throw new Error('The central footer site has not been configured.');
    }

    const currentSite = new URL(this.context.pageContext.web.absoluteUrl);
    const footerSite = new URL(configuredUrl, currentSite.origin);

    if (
        footerSite.origin !== currentSite.origin ||
        footerSite.username ||
        footerSite.password ||
        footerSite.search ||
        footerSite.hash
    ) {
        throw new Error(
          'The central footer site must be a SharePoint site URL on the same host.'
        );
    }

      return footerSite.href.replace(/\/+$/, '');
  }

  private getFooterAssetUrl(
    configuredUrl: string | undefined,
    defaultPath: string
  ): string {
    const siteUrl = this.getFooterSiteUrl();
    const site = new URL(`${siteUrl}/`);
    const asset = new URL(configuredUrl?.trim() || defaultPath, site);

    if (
      asset.origin !== site.origin ||
      asset.username ||
      asset.password ||
      asset.search ||
      asset.hash ||
      !asset.pathname.toLowerCase().startsWith(site.pathname.toLowerCase())
    ) {
      throw new Error(
        'Footer files must be located within the configured central site.'
      );
    }

    return asset.href;
  }

  private renderApp(): void {
    if (this._footerDisposed || !this.containerEl || !this._isContentPage()) return;
    ReactDom.render(
      React.createElement(AppFooter, {
        data: this._data,
        loadError: this._loadError,
        logoUrl: this.getFooterAssetUrl(
          this.properties.logoImageUrl,
          'SiteAssets/PulseLogos/Pulse-footer-logo.png'
        ),
        canEdit: this._canEdit && !!this._data && !this._loadError,
        onSave: (d) => this.saveData(d)
      }),
      this.containerEl
    );
  }

  private async loadData(): Promise<void> {
    this._loadError = '';

    try {
      const url = this.getFooterAssetUrl(
        this.properties.dataJsonUrl,
        'SiteAssets/footer.json'
      );

      const resp: SPHttpClientResponse = await this.context.spHttpClient.get(
        url,
        SPHttpClient.configurations.v1
      );

      if (!resp.ok) {
        if (resp.status === 401 || resp.status === 403) {
          this._loadError = 'Footer links are not available to this account. Contact the site owner if you need access.';
        }
        throw new Error(`Footer data request failed: ${resp.status}`);
      }

      const json = await resp.json();

      assertFooterData(json);
      this._data = cloneFooterData(json);
    } catch (error) {
      this._loadError ||= 'Footer links could not be loaded. Please refresh the page to try again.';

      Log.error(
        LOG_SOURCE,
        error instanceof Error ? error : new Error('Unable to load footer data.')
      );
    }
  }

  private async resolveCanEdit(): Promise<void> {
    this._canEdit = false;

    try {
      const webUrl = this.getFooterSiteUrl();
      const fileUrl = this.getFooterAssetUrl(
        this.properties.dataJsonUrl,
        'SiteAssets/footer.json'
      );

      const filePath = decodeURIComponent(new URL(fileUrl).pathname);
      const escapedPath = this._odataString(filePath);

      const response = await this.context.spHttpClient.get(
        `${webUrl}/_api/web/GetFileByServerRelativePath(decodedurl='${escapedPath}')/ListItemAllFields?$select=EffectiveBasePermissions`,
        SPHttpClient.configurations.v1
      );

      if (!response.ok) return;

      const json: {
        EffectiveBasePermissions?: {
          High: string | number;
          Low: string | number;
        };
      } = await response.json();

      const permissions = json.EffectiveBasePermissions;
      if (!permissions) return;

      const high = Number(permissions.High);
      const low = Number(permissions.Low);
      if (!Number.isFinite(high) || !Number.isFinite(low)) return;

      this._canEdit = new SPPermission({
        High: high,
        Low: low
      }).hasPermission(SPPermission.editListItems);
    } catch {
      this._canEdit = false;
    }
  }

  private _isContentPage(): boolean {
    // The Bottom placeholder exists on app/list/settings screens too. Fail closed:
    // only a Site Pages item (or its site-root welcome URL) gets this footer.
    // Read both the route and public page context: either can change first in SPA navigation.
    try {
      const current = new URL(window.location.href);
      const web = new URL(this.context.pageContext.web.absoluteUrl);
      const normalize = (path: string): string => decodeURIComponent(path).replace(/\/+$/, '').toLowerCase();
      const path = normalize(current.pathname);
      const webPath = normalize(web.pathname);
      const libraryPath = normalize(this.context.pageContext.list?.serverRelativeUrl || '');
      if (current.origin !== web.origin || libraryPath !== `${webPath}/sitepages` ||
        !this.context.pageContext.listItem || /\/(?:_layouts|_api|forms)(?:\/|$)/.test(path)) return false;
      let authoringOrDialog = false;
      current.searchParams.forEach((value, name) => {
        if ((name.toLowerCase() === 'mode' && value.toLowerCase() === 'edit') ||
          (name.toLowerCase() === 'isdlg' && value === '1')) authoringOrDialog = true;
      });
      if (authoringOrDialog) return false;
      return path === webPath || (path.startsWith(`${libraryPath}/`) && path.endsWith('.aspx'));
    } catch {
      return false;
    }
  }

  private _ensureDataLoaded(): void {
    if (this._loadPromise) return;
    // Reading the links must not wait on a separate editor-only permissions request.
    this._loadPromise = Promise.all([
      this.loadData().then(() => { this.renderApp(); }),
      this.resolveCanEdit().then(() => { this.renderApp(); })
    ]).then(() => undefined)
      .catch(error => {
        Log.error(LOG_SOURCE, error instanceof Error ? error : new Error('Unable to initialize footer data.'));
        this.renderApp();
      });
  }

  private _schedulePlacement = (): void => {
    if (this._footerDisposed || this._frame !== undefined) return;
    this._frame = window.requestAnimationFrame(() => {
      this._frame = undefined;
      this._syncPlacement();
    });
  };

  private _syncPlacement = (): void => {
    if (this._footerDisposed) return;
    if (!this._isContentPage()) {
      this._watchLayout(null);
      this._unmountFooter();
      return;
    }
    const pageKey = `${window.location.pathname.toLowerCase()}|${this.context.pageContext.listItem?.id}`;
    if (this._mountedPageKey !== pageKey) this._unmountFooter();

    const connected = document.querySelector(HOST_SELECTOR);
    this._watchLayout(document.getElementById('spPageCanvasContent'));
    const placement = !connected || connected === this.containerEl ?
      findFooterPlacement(document, window, this.containerEl) : undefined;
    if (!placement || (connected && connected !== this.containerEl)) {
      this._unmountFooter();
      return;
    }

    const needsRender = !this.containerEl;
    if (!this.containerEl) {
      this.containerEl = document.createElement('div');
      this.containerEl.setAttribute('data-app-footer', 'true');
      this.containerEl.style.width = '100%';
      this.containerEl.style.minWidth = '0';
      this.containerEl.style.boxSizing = 'border-box';
    }
    const container = this.containerEl;
    if (container.getAttribute('data-pulse-footer-placement') !== placement.kind) {
      container.setAttribute('data-pulse-footer-placement', placement.kind);
      container.style.flex = placement.kind === 'native' ? '1 1 100%' : '0 0 auto';
    }
    // Keep it after comments or other content added late to this same scroll body.
    // Move the existing React host, without losing state or touching host siblings.
    if (placement.host.lastElementChild !== container) placement.host.appendChild(container);
    this._mountedPageKey = pageKey;
    this._setNativeStyles(placement.kind === 'native');
    this._ensureDataLoaded();
    if (needsRender) this.renderApp();
  };

  private _watchLayout(canvas: HTMLElement | null): void {
    const observer = this._layoutObserver;
    if (!observer) return;
    // SharePoint can resize a wrapper while its overflowing canvas stays the
    // same height. Observe that chain, including when there is no safe host yet.
    const layout: HTMLElement[] = [];
    for (let el = canvas; el && el !== document.body; el = el.parentElement) layout.push(el);
    if (layout.length === this._observedLayout.length &&
      layout.every((el, i) => el === this._observedLayout[i])) return;
    observer.disconnect();
    this._observedLayout = layout;
    for (const el of layout) observer.observe(el);
  }

  private _setNativeStyles(active: boolean): void {
    if (active && !this._nativeStyle) {
      const style = document.createElement('style');
      style.setAttribute('data-pulse-footer-native-styles', '');
      // Rules apply ONLY to the native footer that contains our mounted host.
      style.textContent = `
        ${NATIVE_OWNER}, footer:has(${NATIVE_OWNER}) {
          background: transparent !important; border: 0 !important;
          padding: 0 !important; margin: 0 !important; min-height: 0 !important; gap: 0 !important;
        }
        ${NATIVE_OWNER} > :not([data-pulse-footer-placement]) { display: none !important; }
      `;
      document.head.appendChild(style);
      this._nativeStyle = style;
    } else if (!active && this._nativeStyle) {
      this._nativeStyle.remove();
      this._nativeStyle = undefined;
    }
  }

  private _unmountFooter(): void {
    if (this.containerEl) {
      ReactDom.unmountComponentAtNode(this.containerEl);
      this.containerEl.remove();
      this.containerEl = undefined;
    }
    this._setNativeStyles(false);
    this._mountedPageKey = '';
  }

  private _odataString(value: string): string {
    return encodeURIComponent(value.replace(/'/g, "''")).replace(/'/g, '%27');
  }

  private async saveData(data: FooterData): Promise<void> {
    try {
      if (!this._canEdit || this._footerDisposed) throw new Error('Footer editing is unavailable.');
      assertFooterData(data);
      const webUrl = this.getFooterSiteUrl();
      const url = this.getFooterAssetUrl(
        this.properties.dataJsonUrl,
        'SiteAssets/footer.json'
    );
      const sr = decodeURIComponent(new URL(url).pathname);
      const putUrl = `${webUrl}/_api/web/GetFileByServerRelativePath(decodedurl='${this._odataString(sr)}')/$value`;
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
        const addUrl = `${webUrl}/_api/web/GetFolderByServerRelativePath(decodedurl='${this._odataString(folder)}')/Files/add(url='${this._odataString(fileName)}',overwrite=false)`;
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
      // Display the content that SharePoint successfully saved.
      this._data = cloneFooterData(data);
      this._loadError = '';
      this.renderApp();
    } catch (error) {
      throw error instanceof Error
        ? error
        : new Error('Unable to save the footer.');
    }
  }

}
