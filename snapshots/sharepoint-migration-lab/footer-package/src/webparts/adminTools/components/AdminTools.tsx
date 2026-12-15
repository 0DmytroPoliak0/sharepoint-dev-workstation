import * as React from 'react';
import styles from './AdminTools.module.scss';
import type { IAdminToolsProps } from './IAdminToolsProps';
import { spfi } from '@pnp/sp';
import { SPFx } from '@pnp/sp/behaviors/spfx';
import '@pnp/sp/presets/all';
import { WebProvisioner, type Schema } from 'sp-js-provisioning';

type StatusType = 'error' | 'success' | 'info';

interface IPanelStatus {
  type: StatusType;
  message: string;
}

interface IAdminToolsState {
  permissionLoading: boolean;
  isAuthorized: boolean;
  targetSiteUrl: string;
  targetSiteTitle: string;
  isConnected: boolean;
  connectionStatus?: IPanelStatus;
  docLibraryTitle: string;
  contactListTitle: string;
  isBusy: boolean;
  busyMessage?: string;
  docStatus?: IPanelStatus;
  contactStatus?: IPanelStatus;
}

const PERMISSIONKIND_FULLMASK = 65; // SharePoint "Full Control"
const PERMISSIONKIND_MANAGEWEB = 31;
const PERMISSIONKIND_MANAGEPERMISSIONS = 26;
const PERMISSIONKIND_MANAGELISTS = 12;

export default class AdminTools extends React.Component<IAdminToolsProps, IAdminToolsState> {
  public state: IAdminToolsState = {
    permissionLoading: false,
    isAuthorized: false,
    targetSiteUrl: '',
    targetSiteTitle: '',
    isConnected: false,
    docLibraryTitle: '',
    contactListTitle: '',
    isBusy: false
  };

  private _getSp(targetSiteUrl?: string) {
    // `SPFx` behavior reads digest info from `pageContext.legacyPageContext`.
    const baseUrl = (targetSiteUrl || '').trim();
    if (baseUrl) {
      return spfi(baseUrl).using(SPFx({ pageContext: this.props.spfxPageContext }));
    }
    return spfi().using(SPFx({ pageContext: this.props.spfxPageContext }));
  }

  private _escapeODataString(value: string): string {
    // OData uses single quotes for strings; embedded quotes are escaped by doubling them.
    return value.replace(/'/g, "''");
  }

  private async _listExists(sp: any, title: string): Promise<boolean> {
    const escaped = this._escapeODataString(title);
    const results: Array<{ Id?: string; Title?: string }> = await sp.web.lists
      .filter(`Title eq '${escaped}'`)
      .top(1)
      .select('Id', 'Title')();
    return (results || []).length > 0;
  }

  private async _getContentTypeStringId(sp: any, contentTypeName: string): Promise<string> {
    const normalize = (value: string): string =>
      (value || '')
        .replace(/\s+/g, ' ')
        .trim()
        .toLowerCase();

    const target = normalize(contentTypeName);

    // Fast path: direct OData filter by exact name.
    try {
      const escaped = this._escapeODataString(contentTypeName);
      const exactResults: Array<{ StringId?: string; Name?: string }> = await sp.web.contentTypes
        .filter(`Name eq '${escaped}'`)
        .top(5)
        .select('Name', 'StringId')();

      const exactMatch = (exactResults || []).find((ct) => normalize(ct.Name || '') === target);
      if (exactMatch?.StringId) {
        return exactMatch.StringId;
      }
    } catch {
      // fall through to full enumeration
    }

    // Fallback path: enumerate and match by normalized name.
    const allContentTypes: Array<{ Name?: string; StringId?: string }> = await sp.web.contentTypes
      .top(500)
      .select('Name', 'StringId')();

    const direct = (allContentTypes || []).find((ct) => normalize(ct.Name || '') === target);
    if (direct?.StringId) {
      return direct.StringId;
    }

    // Last-resort fuzzy match for spacing/punctuation inconsistencies.
    const fuzzy = (allContentTypes || []).find((ct) => {
      const n = normalize(ct.Name || '');
      return n.includes(target) || target.includes(n);
    });

    if (fuzzy?.StringId) {
      return fuzzy.StringId;
    }

    const available = (allContentTypes || [])
      .map((ct) => ct.Name || '')
      .filter((name) => !!name)
      .slice(0, 20)
      .join(', ');

    throw new Error(
      `Content type not found on the site web: "${contentTypeName}". Available content types (first 20): ${available}`
    );
  }

  private async _safeAddViewField(view: any, fieldInternalName: string): Promise<void> {
    try {
      await view.fields.add(fieldInternalName);
    } catch {
      // Ignore if field is already present or cannot be added.
    }
  }

  private async _delay(ms: number): Promise<void> {
    await new Promise((resolve) => setTimeout(resolve, ms));
  }

  private async _resolveListFieldInternalName(
    list: any,
    options: {
      preferredInternalName: string;
      fallbackDisplayNames?: string[];
      retries?: number;
      delayMs?: number;
    }
  ): Promise<string> {
    const preferred = (options.preferredInternalName || '').trim().toLowerCase();
    const fallbackNames = (options.fallbackDisplayNames || []).map((n) => n.trim().toLowerCase());
    const retries = options.retries ?? 6;
    const delayMs = options.delayMs ?? 1000;

    let lastFields: Array<{ InternalName?: string; Title?: string }> = [];

    for (let i = 0; i < retries; i++) {
      const fields: Array<{ InternalName?: string; Title?: string }> = await list.fields
        .select('InternalName', 'Title')
        .top(500)();
      lastFields = fields || [];

      const byInternal = lastFields.find(
        (f) => ((f.InternalName || '').trim().toLowerCase() === preferred)
      );
      if (byInternal?.InternalName) {
        return byInternal.InternalName;
      }

      const byTitle = lastFields.find((f) =>
        fallbackNames.indexOf((f.Title || '').trim().toLowerCase()) !== -1
      );
      if (byTitle?.InternalName) {
        return byTitle.InternalName;
      }

      if (i < retries - 1) {
        await this._delay(delayMs);
      }
    }

    const sample = lastFields
      .map((f) => `${f.Title || '(no title)'} [${f.InternalName || '(no internal name)'}]`)
      .slice(0, 30)
      .join(', ');

    throw new Error(
      `Column "${options.preferredInternalName}" not found on library fields after retry. Available fields (first 30): ${sample}`
    );
  }

  private async _navigateToList(sp: any, listTitle: string, targetSiteUrl: string): Promise<void> {
    const listInfo = await sp.web.lists
      .getByTitle(listTitle)
      .select('RootFolder/ServerRelativeUrl')
      .expand('RootFolder')();

    const serverRelativeUrl = listInfo?.RootFolder?.ServerRelativeUrl;
    if (!serverRelativeUrl) {
      throw new Error(`Created list "${listTitle}" but failed to resolve its URL.`);
    }

    // ServerRelativeUrl already contains "/sites/<site>/...". Build URL from origin to avoid duplicate site segments.
    const normalizedServerRelative = serverRelativeUrl.startsWith('/')
      ? serverRelativeUrl
      : `/${serverRelativeUrl}`;
    const origin = new URL(targetSiteUrl).origin;
    window.location.href = `${origin}${normalizedServerRelative}`;
  }

  private _escapeXml(value: string): string {
    return value
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&apos;');
  }

  private async _ensureContactView(options: {
    list: any;
    viewTitle: string;
    viewXml: string;
    viewFieldInternalNames: string[];
    defaultView: boolean;
  }): Promise<void> {
    const { list, viewTitle, viewXml, viewFieldInternalNames, defaultView } = options;

    let view: any;
    try {
      await list.views.getByTitle(viewTitle)();
      view = list.views.getByTitle(viewTitle);
    } catch {
      const created = await list.views.add(viewTitle, false, { DefaultView: defaultView });
      view = created.view;
    }

    await view.setViewXml(viewXml);

    // Ensure visible columns are correct.
    await view.fields.removeAll();
    const uniqueFields = Array.from(new Set(viewFieldInternalNames)).filter(Boolean);
    for (const f of uniqueFields) {
      try {
        await view.fields.add(f);
      } catch {
        // Ignore fields that cannot be added to this view.
      }
    }

    if (defaultView) {
      await view.update({ DefaultView: true });
    }
  }

  private _groupedViewXml(options: {
    viewTitle: string;
    groupFieldInternalName: string;
    topicFieldInternalName: string;
    categoryFieldInternalName: string;
    defaultView: boolean;
  }): string {
    const { viewTitle, groupFieldInternalName, topicFieldInternalName, categoryFieldInternalName, defaultView } = options;

    // Minimal ListViewXml for grouped views.
    // If your tenant requires stricter schema, we can adjust based on an existing view's XML.
    return `
<View
  Type="HTML"
  DisplayName="${viewTitle}"
  Name="${viewTitle}"
  Scope="RecursiveAll"
  TabularView="TRUE"
  ${defaultView ? 'DefaultView="TRUE"' : ''}
>
  <Query>
    <GroupBy Collapse="TRUE">
      <FieldRef Name="${groupFieldInternalName}" />
    </GroupBy>
  </Query>
  <ViewFields>
    <FieldRef Name="LinkFilenameNoMenu" />
    <FieldRef Name="${topicFieldInternalName}" />
    <FieldRef Name="${categoryFieldInternalName}" />
  </ViewFields>
  <RowLimit Paged="TRUE">30</RowLimit>
</View>`.trim();
  }

  private async _ensureGroupedView(options: {
    list: any;
    viewTitle: string;
    groupFieldInternalName: string;
    topicFieldInternalName: string;
    categoryFieldInternalName: string;
    defaultView: boolean;
  }): Promise<void> {
    const { list, viewTitle, groupFieldInternalName, topicFieldInternalName, categoryFieldInternalName, defaultView } = options;

    let view: any;
    try {
      // Throws if view does not exist.
      await list.views.getByTitle(viewTitle)();
      view = list.views.getByTitle(viewTitle);
    } catch {
      const created = await list.views.add(viewTitle, false, { DefaultView: defaultView });
      view = created.view;
    }

    await view.setViewXml(
      this._groupedViewXml({
        viewTitle,
        groupFieldInternalName,
        topicFieldInternalName,
        categoryFieldInternalName,
        defaultView
      })
    );

    await this._safeAddViewField(view, 'LinkFilenameNoMenu');
    await this._safeAddViewField(view, topicFieldInternalName);
    await this._safeAddViewField(view, categoryFieldInternalName);

    // Make sure DefaultView is set even if setViewXml doesn't reflect it.
    await view.update({ DefaultView: defaultView });
  }

  private async _setDocumentLibraryPermissions(sp: any, listTitle: string): Promise<void> {
    const list = sp.web.lists.getByTitle(listTitle);

    // Break inheritance and remove inherited permissions.
    await list.breakRoleInheritance(false, true);

    const groupName = `${(this.state.targetSiteTitle || this.props.siteTitle)} FH document library contributors`;
    let group: { Id: number };
    try {
      group = await sp.web.siteGroups.getByName(groupName)();
    } catch {
      // Create missing group at runtime, using the real current site title in its name.
      try {
        const addResult = await sp.web.siteGroups.add({
          Title: groupName,
          Description: 'Contributors group for Pulse document libraries.'
        });
        group = { Id: addResult.data.Id };
      } catch (createError: any) {
        throw new Error(
          `Step failed: grant library permissions. Unable to find or create SharePoint group "${groupName}".`
        );
      }
    }

    // Permission level name is tenant-specific; try a few reasonable variants.
    const roleDefinitionNameCandidates = [
      'Contribute',
      'document library contributors access',
      'Document library contributors access',
      'Document Library Contributors Access',
      'Document Library Contributors'
    ];

    let roleDefinitionId: number | undefined;
    for (const roleName of roleDefinitionNameCandidates) {
      try {
        // Role definitions live at web scope; resolve from web for reliability.
        const roleDef = await sp.web.roleDefinitions.getByName(roleName)();
        roleDefinitionId = roleDef.Id;
        break;
      } catch {
        // keep trying
      }
    }

    if (!roleDefinitionId) {
      throw new Error(
        `Step failed: grant library permissions. Could not find role definition ` +
        `"document library contributors access" on list "${listTitle}".`
      );
    }

    await list.roleAssignments.add(group.Id, roleDefinitionId);
  }

  private _normalizeTargetSiteUrl(raw: string): string {
    return (raw || '').trim().replace(/\/+$/, '');
  }

  private async _checkAuthorization(sp: any): Promise<boolean> {

    // If the user has any of these permissions, they should be allowed to run provisioning actions.
    // (Requiring Owners-group membership is fragile due to loginName formatting differences.)
    let hasRequiredPermissions = false;
    try {
      hasRequiredPermissions =
        (await sp.web.currentUserHasPermissions(PERMISSIONKIND_FULLMASK)) ||
        (await sp.web.currentUserHasPermissions(PERMISSIONKIND_MANAGEWEB)) ||
        (await sp.web.currentUserHasPermissions(PERMISSIONKIND_MANAGEPERMISSIONS)) ||
        (await sp.web.currentUserHasPermissions(PERMISSIONKIND_MANAGELISTS));
    } catch (e) {
      // We'll fall back to Owners-group membership below.
      // eslint-disable-next-line no-console
      console.error('AdminTools: currentUserHasPermissions failed', e);
      hasRequiredPermissions = false;
    }

    // Owners-group membership is a secondary signal. If the lookup fails, we should not deny access
    // if the user has sufficient permissions already.
    let isOwnerMember = false;
    try {
      const loginName = (this.props.userLoginName || '').trim();
      if (loginName) {
        await sp.web.associatedOwnerGroup.users.getByLoginName(loginName)();
        isOwnerMember = true;
      }
    } catch (e) {
      // eslint-disable-next-line no-console
      console.error('AdminTools: associatedOwnerGroup.users lookup failed', e);
      isOwnerMember = false;
    }

    return hasRequiredPermissions || isOwnerMember;
  }

  private async _testConnection(): Promise<void> {
    const targetSiteUrl = this._normalizeTargetSiteUrl(this.state.targetSiteUrl);
    if (!targetSiteUrl) {
      this.setState({
        connectionStatus: { type: 'error', message: 'Target site URL is required.' },
        isConnected: false,
        isAuthorized: false,
        targetSiteTitle: ''
      });
      return;
    }

    this.setState({
      isBusy: true,
      busyMessage: 'Testing connection...',
      connectionStatus: undefined
    });

    try {
      const sp = this._getSp(targetSiteUrl);
      const webInfo = await sp.web.select('Title', 'Url')();
      const authorized = await this._checkAuthorization(sp);

      this.setState({
        isConnected: true,
        isAuthorized: authorized,
        targetSiteTitle: webInfo?.Title || '',
        targetSiteUrl,
        connectionStatus: authorized
          ? { type: 'success', message: `Connected to ${webInfo?.Title || targetSiteUrl}.` }
          : { type: 'error', message: 'Connected, but you do not have required permissions on target site.' }
      });
    } catch (e: any) {
      this.setState({
        isConnected: false,
        isAuthorized: false,
        targetSiteTitle: '',
        connectionStatus: { type: 'error', message: e?.message || 'Failed to connect to target site.' }
      });
    } finally {
      this.setState({ isBusy: false, busyMessage: undefined });
    }
  }

  private async _createDocumentLibrary(): Promise<void> {
    if (!this.state.isConnected) {
      this.setState({
        docStatus: { type: 'error', message: 'Run Test Connection first.' }
      });
      return;
    }

    if (!this.state.isAuthorized) {
      this.setState({
        docStatus: { type: 'error', message: 'You do not have required permissions on target site.' }
      });
      return;
    }

    const title = (this.state.docLibraryTitle || '').trim();
    if (!title) {
      this.setState({
        docStatus: { type: 'error', message: 'Document library title is required.' }
      });
      return;
    }

    this.setState({ isBusy: true, busyMessage: 'Creating document library...', docStatus: undefined });
    let currentStep = 'initialize document library creation';
    try {
      const sp = this._getSp(this.state.targetSiteUrl);
      currentStep = 'check whether list already exists';
      if (await this._listExists(sp, title)) {
        throw new Error(`A list/library with the title "${title}" already exists.`);
      }

      // Your spec mentions two content types already existing on the site:
      // - "Pulse link to document"
      // - "FH Pulse document"
      currentStep = 'resolve required content types';
      const pulseDocumentContentTypeId = await this._getContentTypeStringId(sp, 'FH Pulse document');
      const pulseLinkContentTypeId = await this._getContentTypeStringId(sp, 'Pulse link to document');

      const prov = new WebProvisioner(sp.web).setup({
        spfxContext: this.props.spfxPageContext,
        logging: {
          prefix: 'AdminTools',
          activeLogLevel: 2 // Warning
        }
      });
      const template: Schema = {
        Lists: [
          {
            Title: title,
            Description: '',
            Template: 101, // Document Library
            ContentTypesEnabled: true,
            RemoveExistingContentTypes: true,
            ContentTypeBindings: [
              { ContentTypeID: pulseDocumentContentTypeId },
              { ContentTypeID: pulseLinkContentTypeId }
            ]
          }
        ]
      };

      currentStep = 'create document library and bind content types';
      await prov.applyTemplate(template);

      const list = sp.web.lists.getByTitle(title);

      // Delete the default "Document" content type if present.
      currentStep = 'remove default Document content type';
      try {
        const documentCts: Array<{ StringId?: string }> = await list.contentTypes
          .filter(`Name eq 'Document'`)
          .top(1)
          .select('StringId')();
        const stringId = documentCts?.[0]?.StringId;
        if (stringId) {
          await list.contentTypes.getById(stringId).delete();
        }
      } catch {
        // If it can't be deleted, continue with the rest of the setup.
      }

      // Views:
      // - Grouped by Topic (default)
      // - Grouped by Category
      // - Update All Documents view to show Topic and Category
      currentStep = 'resolve Topic/Category fields on library';
      const topicField = await this._resolveListFieldInternalName(list, {
        preferredInternalName: 'FHPulseTopic',
        fallbackDisplayNames: ['Topic']
      });
      const categoryField = await this._resolveListFieldInternalName(list, {
        preferredInternalName: 'FHPulseDocumentCategory',
        fallbackDisplayNames: ['Category']
      });

      currentStep = 'create/update grouped views';
      await this._ensureGroupedView({
        list,
        viewTitle: 'Grouped by Topic',
        groupFieldInternalName: topicField,
        topicFieldInternalName: topicField,
        categoryFieldInternalName: categoryField,
        defaultView: true
      });

      await this._ensureGroupedView({
        list,
        viewTitle: 'Grouped by Category',
        groupFieldInternalName: categoryField,
        topicFieldInternalName: topicField,
        categoryFieldInternalName: categoryField,
        defaultView: false
      });

      currentStep = 'update All Documents view';
      const allDocumentsView = list.views.getByTitle('All Documents');
      await this._safeAddViewField(allDocumentsView, topicField);
      await this._safeAddViewField(allDocumentsView, categoryField);

      // Permissions:
      // Break inheritance and grant the group "[site name] FH document library contributors"
      // the "document library contributors access" permission level.
      currentStep = 'break inheritance and grant contributor group permissions';
      await this._setDocumentLibraryPermissions(sp, title);

      this.setState({
        docStatus: { type: 'success', message: `Document library "${title}" created successfully.` }
      });
      await this._navigateToList(sp, title, this.state.targetSiteUrl);
    } catch (e: any) {
      this.setState({
        docStatus: {
          type: 'error',
          message: `Step failed: ${currentStep}. ${e?.message || 'Failed to create the document library.'}`
        }
      });
    } finally {
      this.setState({ isBusy: false, busyMessage: undefined });
    }
  }

  private async _createContactList(): Promise<void> {
    if (!this.state.isConnected) {
      this.setState({
        contactStatus: { type: 'error', message: 'Run Test Connection first.' }
      });
      return;
    }

    if (!this.state.isAuthorized) {
      this.setState({
        contactStatus: { type: 'error', message: 'You do not have required permissions on target site.' }
      });
      return;
    }

    const title = (this.state.contactListTitle || '').trim();
    if (!title) {
      this.setState({
        contactStatus: { type: 'error', message: 'Contact list title is required.' }
      });
      return;
    }

    this.setState({ isBusy: true, busyMessage: 'Creating contact list...', contactStatus: undefined });
    try {
      const sp = this._getSp(this.state.targetSiteUrl);
      if (await this._listExists(sp, title)) {
        throw new Error(`A list/library with the title "${title}" already exists.`);
      }

      const prov = new WebProvisioner(sp.web).setup({
        spfxContext: this.props.spfxPageContext,
        logging: {
          prefix: 'AdminTools',
          activeLogLevel: 2 // Warning
        }
      });

      // FH Contact content type is expected to already exist on the site.
      const fhContactContentTypeId = await this._getContentTypeStringId(sp, 'FH Contact');

      // Create contacts list with FH Contact content type (remove default types).
      const template: Schema = {
        Lists: [
          {
            Title: title,
            Description: '',
            Template: 100, // Custom List
            ContentTypesEnabled: true,
            RemoveExistingContentTypes: true,
            ContentTypeBindings: [
              { ContentTypeID: fhContactContentTypeId }
            ],
            AdditionalSettings: {
              // From requirements
              EnableAttachments: false,
              EnableModeration: false,
              EnableVersioning: true,
              EnableMinorVersions: false,
              EnableFolderCreation: false,
              NoCrawl: true,
              ForceCheckout: false
            }
          }
        ]
      };

      await prov.applyTemplate(template);

      const list = sp.web.lists.getByTitle(title);

      // Apply remaining settings (and max versions) using list MERGE.
      await list.update({
        ContentTypesEnabled: true,
        MajorVersionLimit: 50,
        DisableCommenting: true,
        EnableAttachments: false,
        EnableModeration: false,
        NoCrawl: true,
        EnableFolderCreation: false,
        EnableVersioning: true,
        EnableMinorVersions: false
      } as any);

      const fieldInfos: Array<{
        Title: string;
        InternalName: string;
        Hidden?: boolean;
        TypeAsString?: string;
      }> = await list.fields.select('Title', 'InternalName', 'Hidden', 'TypeAsString')();

      const byTitle = (t: string) =>
        (fieldInfos || []).find((f) => (f.Title || '') === t);
      const containsTitle = (needle: string) =>
        (fieldInfos || []).find((f) => (f.Title || '').toLowerCase().includes(needle.toLowerCase()));

      const contactGroup = byTitle('Contact group') || containsTitle('contact group');
      const supportArea = byTitle('Support area') || containsTitle('support area');
      const supports = byTitle('Supports') || containsTitle('supports');
      const picture = byTitle('Picture') || containsTitle('picture');
      const contact = byTitle('Contact') || containsTitle('contact');

      if (!contactGroup?.InternalName || !supportArea?.InternalName) {
        throw new Error('Required fields not found on list. Expected "Contact group" and "Support area".');
      }

      const xmlValueType = (f?: { TypeAsString?: string }): string => {
        const t = (f?.TypeAsString || '').toLowerCase();
        return t.includes('choice') ? 'Choice' : 'Text';
      };

      const viewValueType = xmlValueType(contactGroup);

      const viewFieldsGroup1 = [
        'Title',
        contactGroup.InternalName,
        supportArea.InternalName,
        supports?.InternalName,
        picture?.InternalName,
        contact?.InternalName
      ].filter(Boolean) as string[];

      const viewFieldsAllItems = [
        'Title',
        contactGroup.InternalName,
        supportArea.InternalName,
        supports?.InternalName,
        contact?.InternalName
      ].filter(Boolean) as string[];

      const visibleFieldInternalNames = (fieldInfos || [])
        .filter((f) => !f.Hidden)
        .map((f) => f.InternalName)
        .filter(Boolean)
        // Avoid common system fields that can break view creation.
        .filter((n) => ['Attachments', 'LinkTitle', 'ID'].indexOf(n) === -1);

      const buildContactViewXml = (options: {
        viewTitle: string;
        defaultView: boolean;
        whereEq?: { fieldInternalName: string; value: string; valueType: string };
        orderBy: string[];
        viewFields: string[];
      }): string => {
        const whereXml = options.whereEq
          ? `<Where><Eq><FieldRef Name="${options.whereEq.fieldInternalName}" /><Value Type="${options.whereEq.valueType}">${this._escapeXml(
              options.whereEq.value
            )}</Value></Eq></Where>`
          : '';

        const orderByXml = `<OrderBy>${options.orderBy
          .map((f) => `<FieldRef Name="${f}" Ascending="TRUE" />`)
          .join('')}</OrderBy>`;

        return `
<View
  Type="HTML"
  DisplayName="${this._escapeXml(options.viewTitle)}"
  Name="${this._escapeXml(options.viewTitle)}"
  Scope="RecursiveAll"
  TabularView="TRUE"
  ${options.defaultView ? 'DefaultView="TRUE"' : ''}
>
  <Query>
    ${whereXml}
    ${orderByXml}
  </Query>
  <ViewFields>
    ${options.viewFields
      .map((f) => `<FieldRef Name="${this._escapeXml(f)}" />`)
      .join('')}
  </ViewFields>
  <RowLimit Paged="TRUE">30</RowLimit>
</View>`.trim();
      };

      await this._ensureContactView({
        list,
        viewTitle: 'Group 1',
        defaultView: true,
        viewFieldInternalNames: viewFieldsGroup1,
        viewXml: buildContactViewXml({
          viewTitle: 'Group 1',
          defaultView: true,
          whereEq: {
            fieldInternalName: contactGroup.InternalName,
            value: 'Group 1',
            valueType: viewValueType
          },
          orderBy: [supportArea.InternalName],
          viewFields: viewFieldsGroup1
        })
      });

      await this._ensureContactView({
        list,
        viewTitle: 'All Items',
        defaultView: false,
        viewFieldInternalNames: viewFieldsAllItems,
        viewXml: buildContactViewXml({
          viewTitle: 'All Items',
          defaultView: false,
          orderBy: [contactGroup.InternalName, supportArea.InternalName],
          viewFields: viewFieldsAllItems
        })
      });

      await this._ensureContactView({
        list,
        viewTitle: 'All Items - all columns',
        defaultView: false,
        viewFieldInternalNames: visibleFieldInternalNames,
        viewXml: buildContactViewXml({
          viewTitle: 'All Items - all columns',
          defaultView: false,
          orderBy: [contactGroup.InternalName, supportArea.InternalName],
          viewFields: visibleFieldInternalNames
        })
      });

      this.setState({
        contactStatus: { type: 'success', message: `Contact list "${title}" created successfully.` }
      });
      await this._navigateToList(sp, title, this.state.targetSiteUrl);
    } catch (e: any) {
      this.setState({
        contactStatus: {
          type: 'error',
          message: e?.message || 'Failed to create the contact list.'
        }
      });
    } finally {
      this.setState({ isBusy: false, busyMessage: undefined });
    }
  }

  public render(): React.ReactElement<IAdminToolsProps> {
    const { hasTeamsContext } = this.props;

    return (
      <section className={`${styles.adminTools} ${hasTeamsContext ? styles.teams : ''}`}>
        <div className={`${styles.panel} ${styles.panelWithOverlay}`}>
          {this.state.isBusy && (
            <div className={styles.busyOverlay} role="status" aria-live="polite">
              <div className={styles.spinner} />
              <div className={styles.busyText}>{this.state.busyMessage || 'Working...'}</div>
            </div>
          )}
          <div className={styles.section}>
            <div className={styles.sectionTitle}>Target site connection</div>
            <div className={styles.fieldRow}>
              <input
                className={styles.textInput}
                type="text"
                value={this.state.targetSiteUrl}
                disabled={this.state.isBusy}
                onChange={(e) => this.setState({ targetSiteUrl: e.target.value })}
                placeholder="Enter target site URL (https://.../sites/...)"
              />
              <button
                className={styles.primaryButton}
                type="button"
                disabled={this.state.isBusy}
                onClick={() => this._testConnection()}
              >
                Test Connection
              </button>
            </div>
            {this.state.connectionStatus && (
              <div
                className={`${styles.status} ${
                  this.state.connectionStatus.type === 'error'
                    ? styles.statusError
                    : this.state.connectionStatus.type === 'success'
                      ? styles.statusSuccess
                      : styles.statusInfo
                }`}
              >
                {this.state.connectionStatus.message}
              </div>
            )}
          </div>

          {!this.state.isConnected && (
            <div className={`${styles.status} ${styles.statusInfo}`}>
              Connect to a target site first.
            </div>
          )}

          {this.state.isConnected && !this.state.isAuthorized && (
            <div className={`${styles.status} ${styles.statusError}`}>
              You do not have required permissions on the connected target site.
            </div>
          )}

          {this.state.isConnected && this.state.isAuthorized && (
            <>
              <div className={styles.section}>
                <div className={styles.sectionTitle}>Document Library</div>
                <div className={styles.fieldRow}>
                  <input
                    className={styles.textInput}
                    type="text"
                    value={this.state.docLibraryTitle}
                    disabled={this.state.isBusy}
                    onChange={(e) => this.setState({ docLibraryTitle: e.target.value })}
                    placeholder="Enter document library title"
                  />
                  <button
                    className={styles.primaryButton}
                    type="button"
                    disabled={this.state.isBusy}
                    onClick={() => this._createDocumentLibrary()}
                  >
                    Create New Document Library
                  </button>
                </div>
                {this.state.docStatus && (
                  <div
                    className={`${styles.status} ${
                      this.state.docStatus.type === 'error'
                        ? styles.statusError
                        : this.state.docStatus.type === 'success'
                          ? styles.statusSuccess
                          : styles.statusInfo
                    }`}
                  >
                    {this.state.docStatus.message}
                  </div>
                )}
              </div>

              <div className={styles.section}>
                <div className={styles.sectionTitle}>Contact List</div>
                <div className={styles.fieldRow}>
                  <input
                    className={styles.textInput}
                    type="text"
                    value={this.state.contactListTitle}
                    disabled={this.state.isBusy}
                    onChange={(e) => this.setState({ contactListTitle: e.target.value })}
                    placeholder="Enter contact list title"
                  />
                  <button
                    className={styles.primaryButton}
                    type="button"
                    disabled={this.state.isBusy}
                    onClick={() => this._createContactList()}
                  >
                    Create New Contact List
                  </button>
                </div>
                {this.state.contactStatus && (
                  <div
                    className={`${styles.status} ${
                      this.state.contactStatus.type === 'error'
                        ? styles.statusError
                        : this.state.contactStatus.type === 'success'
                          ? styles.statusSuccess
                          : styles.statusInfo
                    }`}
                  >
                    {this.state.contactStatus.message}
                  </div>
                )}
              </div>
            </>
          )}
        </div>
      </section>
    );
  }
}
