import { DisplayMode, Log } from '@microsoft/sp-core-library';
import { SPHttpClient } from '@microsoft/sp-http';
import { SPPermission } from '@microsoft/sp-page-context';
import { BaseClientSideWebPart } from '@microsoft/sp-webpart-base';
import * as React from 'react';
import * as ReactDom from 'react-dom';
import { AppFooter } from '../../extensions/pulseFooter/components/AppFooter';
import { assertFooterData, cloneFooterData, FooterData } from '../../extensions/pulseFooter/components/footerData';

const SOURCE = 'PulsePageFooterWebPart';
const TEST_ORIGIN = 'https://example.sharepoint.com';
const SITE = TEST_ORIGIN + '/sites/pulse-jen-fh';
const FILE = '/sites/pulse-jen-fh/SiteAssets/footer.json';
const LOGO = SITE + '/SiteAssets/PulseLogos/Pulse-footer-logo.png';
const FILE_API = SITE + "/_api/web/GetFileByServerRelativePath(decodedurl='" + encodeURIComponent(FILE) + "')";

export default class PulsePageFooterWebPart extends BaseClientSideWebPart<Record<string, never>> {
  private _active = false;
  private _disposed = false;
  private _data: FooterData | undefined;
  private _loadError: string | undefined;
  private _canEdit = false;

  protected async onInit(): Promise<void> {
    await super.onInit();
    // This pilot must never read or write from a page outside the test tenant.
    if (this._disposed || new URL(this.context.pageContext.web.absoluteUrl).origin !== TEST_ORIGIN) return;
    this._active = true;
    try {
      const [data, canEdit] = await Promise.all([this._loadData(), this._resolveEditPermission()]);
      if (!this._disposed) {
        this._data = data;
        this._canEdit = canEdit;
      }
    } catch (error) {
      if (!this._disposed) {
        this._loadError = 'Footer links could not be loaded. Refresh the page to retry.';
        Log.error(SOURCE, error instanceof Error ? error : new Error('Unable to load the test footer.'));
      }
    }
  }

  public render(): void {
    if (this._disposed || !this._active) return;
    ReactDom.render(
      React.createElement(AppFooter, {
        data: this._data,
        loadError: this._loadError,
        logoUrl: LOGO,
        canEdit: this._editingAvailable(),
        onSave: this._save
      }),
      this.domElement
    );
  }

  protected onDispose(): void {
    this._disposed = true;
    ReactDom.unmountComponentAtNode(this.domElement);
    super.onDispose();
  }

  private _editingAvailable(): boolean {
    return this._active && !this._disposed && this._canEdit && !!this._data &&
      this.displayMode === DisplayMode.Read;
  }

  private async _loadData(): Promise<FooterData> {
    const response = await this.context.spHttpClient.get(TEST_ORIGIN + FILE, SPHttpClient.configurations.v1);
    if (!response.ok) throw new Error('Footer data request failed: ' + response.status);
    const data: unknown = await response.json();
    assertFooterData(data);
    return cloneFooterData(data);
  }

  private async _resolveEditPermission(): Promise<boolean> {
    try {
      const response = await this.context.spHttpClient.get(
        FILE_API + '/ListItemAllFields?$select=EffectiveBasePermissions', SPHttpClient.configurations.v1
      );
      if (!response.ok) return false;
      const body: { EffectiveBasePermissions?: { High: string | number; Low: string | number } } = await response.json();
      if (!body.EffectiveBasePermissions) return false;
      const High = Number(body.EffectiveBasePermissions.High);
      const Low = Number(body.EffectiveBasePermissions.Low);
      return Number.isInteger(High) && Number.isInteger(Low) &&
        new SPPermission({ High, Low }).hasPermission(SPPermission.editListItems);
    } catch {
      return false;
    }
  }

  private _save = async (data: FooterData): Promise<void> => {
    if (!this._editingAvailable()) throw new Error('Footer editing is unavailable.');
    assertFooterData(data);
    const response = await this.context.spHttpClient.fetch(FILE_API + '/$value', SPHttpClient.configurations.v1, {
      method: 'PUT',
      headers: { 'content-type': 'application/json; charset=utf-8', 'IF-MATCH': '*' },
      body: JSON.stringify(data, null, 2)
    });
    // This test pilot updates an existing test file only; never provision or recreate it.
    if (!response.ok) throw new Error('Footer save failed: ' + response.status);
    if (!this._disposed) {
      this._data = cloneFooterData(data);
      this.render();
    }
  };
}
