import * as React from 'react';
import styles from './ContactPageInfo.module.scss';
import type { IContactPageInfoProps } from './IContactPageInfoProps';
import { escape } from '@microsoft/sp-lodash-subset';
import { SPHttpClient } from '@microsoft/sp-http';
import { Icon } from '@fluentui/react/lib/Icon';
import { Persona, PersonaSize } from '@fluentui/react/lib/Persona';

interface ILeaderInfo {
  id?: number;
  title: string;
  email?: string;
}

interface ISharePointPersonValue {
  Id?: number;
  Title?: string;
  EMail?: string;
}

interface IContactData {
  phone?: string;
  tollFree?: string;
  fax?: string;
  email?: string;
  address?: string;
  hours?: string;
  leaders: ILeaderInfo[];
}

interface IContactPageInfoState {
  loading: boolean;
  data: IContactData;
}

export default class ContactPageInfo extends React.Component<IContactPageInfoProps, IContactPageInfoState> {
  public state: IContactPageInfoState = {
    loading: true,
    data: { leaders: [] }
  };

  public async componentDidMount(): Promise<void> {
    await this._loadContactData();
  }

  private _trim(value: unknown): string {
    return typeof value === 'string' ? value.trim() : '';
  }

  private _readLeader(value: unknown): ILeaderInfo | undefined {
    if (!value || typeof value !== 'object') return undefined;

    const person = value as ISharePointPersonValue;
    const title = this._trim(person.Title);
    if (!title) return undefined;

    return {
      id: person.Id,
      title,
      email: this._trim(person.EMail)
    };
  }

  private async _spGet<T>(relativeUrl: string): Promise<T> {
    const requestUrl = `${this.props.webAbsoluteUrl}${relativeUrl}`;
    const response = await this.props.spHttpClient.get(
      requestUrl,
      SPHttpClient.configurations.v1
    );
    if (!response.ok) {
      let bodyText = '';
      try {
        bodyText = await response.text();
      } catch {
        bodyText = '';
      }
      throw new Error(
        `REST request failed: ${response.status} ${response.statusText}. URL: ${requestUrl}. Body: ${bodyText}`
      );
    }
    return (await response.json()) as T;
  }

  private _findInternalName(
    fields: Array<{ Title?: string; InternalName?: string }>,
    titleCandidates: string[],
    internalNameCandidates?: string[]
  ): string | undefined {
    const normalize = (v: string): string => (v || '').trim().toLowerCase().replace(/\s+/g, ' ');
    const candidates = titleCandidates.map(normalize);
    const internalCandidates = (internalNameCandidates || []).map((v) => (v || '').trim().toLowerCase());

    const byInternal = fields.find((f) => internalCandidates.indexOf((f.InternalName || '').trim().toLowerCase()) !== -1);
    if (byInternal?.InternalName) {
      return byInternal.InternalName;
    }

    const byTitle = fields.find((f) => candidates.indexOf(normalize(f.Title || '')) !== -1);
    return byTitle?.InternalName;
  }

  private async _loadContactData(): Promise<void> {
    const { listId, listItemId } = this.props;
    // eslint-disable-next-line no-console
    console.log('ContactPageInfo: page context', {
      listId,
      listItemId,
      webAbsoluteUrl: this.props.webAbsoluteUrl
    });

    try {
      let workingListId = listId;
      let workingListItemId = listItemId;

      // Fallback for contexts where pageContext list/listItem is not reliable.
      if (!workingListId || !workingListItemId) {
        const serverRelativePath = window.location.pathname;
        const fileInfo = await this._spGet<{
          Id?: number;
          ParentList?: { Id?: string };
        }>(
          `/_api/web/GetFileByServerRelativePath(decodedurl='${encodeURIComponent(serverRelativePath)}')/ListItemAllFields?$select=Id,ParentList/Id&$expand=ParentList`
        );

        if (fileInfo?.ParentList?.Id && fileInfo?.Id) {
          workingListId = fileInfo.ParentList.Id;
          workingListItemId = fileInfo.Id;
          // eslint-disable-next-line no-console
          console.log('ContactPageInfo: fallback page file context', {
            serverRelativePath,
            listId: workingListId,
            listItemId: workingListItemId
          });
        }
      }

      if (!workingListId || !workingListItemId) {
        this.setState({ loading: false });
        return;
      }

      const normalizedListId = workingListId.replace(/[{}]/g, '');

      const fieldsResponse = await this._spGet<{
        value: Array<{ Title?: string; InternalName?: string; Hidden?: boolean }>;
      }>(`/_api/web/lists(guid'${normalizedListId}')/fields?$select=Title,InternalName,Hidden`);
      const fields = fieldsResponse.value || [];
      // eslint-disable-next-line no-console
      console.log('ContactPageInfo: retrieved fields', fields);

      const phoneInternal = this._findInternalName(
        fields,
        ['Phone', 'Contact Phone'],
        ['FHPulsePhone', 'FHPulseContactPhone']
      );
      const tollFreeInternal = this._findInternalName(
        fields,
        ['Contact Toll free', 'Toll-free', 'Toll free'],
        ['FHPulseContactTollfree', 'FHPulseContactTollFree', 'FHPulseTollfree', 'FHPulseTollFree']
      );
      const faxInternal = this._findInternalName(
        fields,
        ['Contact Fax', 'Fax'],
        ['FHPulseContactFax', 'FHPulseFax']
      );
      const emailInternal = this._findInternalName(
        fields,
        ['Contact Email', 'Email'],
        ['FHPulseContactEmail', 'FHPulseEmail']
      );
      const addressInternal = this._findInternalName(
        fields,
        ['Contact Address', 'Address'],
        ['FHPulseAddress']
      );
      const hoursInternal = this._findInternalName(
        fields,
        ['Contact Hours', 'Hours'],
        ['FHPulseContactHours', 'FHPulseHours']
      );
      const leadersInternal = this._findInternalName(
        fields,
        ['Contact Leaders', 'Leaders'],
        ['FHPulseContactLeaders', 'FHPulseLeaders']
      );
      // eslint-disable-next-line no-console
      console.log('ContactPageInfo: mapped internal names', {
        phoneInternal,
        tollFreeInternal,
        faxInternal,
        emailInternal,
        addressInternal,
        hoursInternal,
        leadersInternal
      });

      const selectParts: string[] = [];
      const expandParts: string[] = [];

      const pushIf = (v?: string): void => {
        if (v) selectParts.push(v);
      };

      pushIf(phoneInternal);
      pushIf(tollFreeInternal);
      pushIf(faxInternal);
      pushIf(emailInternal);
      pushIf(addressInternal);
      pushIf(hoursInternal);

      if (leadersInternal) {
        selectParts.push(`${leadersInternal}/Id`, `${leadersInternal}/Title`, `${leadersInternal}/EMail`);
        expandParts.push(leadersInternal);
      }

      if (selectParts.length === 0) {
        // eslint-disable-next-line no-console
        console.warn('ContactPageInfo: no mapped metadata fields were resolved from page fields.', {
          availableFields: fields.map((f) => ({ title: f.Title, internalName: f.InternalName }))
        });
        this.setState({ loading: false, data: { leaders: [] } });
        return;
      }

      const selectQuery = encodeURIComponent(selectParts.join(','));
      const expandQuery = expandParts.length > 0 ? `&$expand=${encodeURIComponent(expandParts.join(','))}` : '';
      const item = await this._spGet<Record<string, unknown>>(
        `/_api/web/lists(guid'${normalizedListId}')/items(${workingListItemId})?$select=${selectQuery}${expandQuery}`
      );
      // eslint-disable-next-line no-console
      console.log('ContactPageInfo: raw item payload', item);

      const toStringValue = (internalName?: string): string =>
        internalName ? this._trim(item[internalName]) : '';

      const parseLeaders = (): ILeaderInfo[] => {
        if (!leadersInternal) return [];
        const raw = item[leadersInternal];
        if (!raw) return [];
        if (Array.isArray(raw)) {
          return raw
            .map((value) => this._readLeader(value))
            .filter((leader): leader is ILeaderInfo => !!leader);
        }
        if (typeof raw === 'object' && 'results' in raw) {
          const results = (raw as { results?: unknown }).results;
          if (Array.isArray(results)) {
            return results
              .map((value) => this._readLeader(value))
              .filter((leader): leader is ILeaderInfo => !!leader);
          }
        }
        const leader = this._readLeader(raw);
        return leader ? [leader] : [];
      };

      this.setState({
        loading: false,
        data: {
          phone: toStringValue(phoneInternal),
          tollFree: toStringValue(tollFreeInternal),
          fax: toStringValue(faxInternal),
          email: toStringValue(emailInternal),
          address: toStringValue(addressInternal),
          hours: toStringValue(hoursInternal),
          leaders: parseLeaders()
        }
      });
      // eslint-disable-next-line no-console
      console.log('ContactPageInfo: final mapped data', {
        phone: toStringValue(phoneInternal),
        tollFree: toStringValue(tollFreeInternal),
        fax: toStringValue(faxInternal),
        email: toStringValue(emailInternal),
        address: toStringValue(addressInternal),
        hours: toStringValue(hoursInternal),
        leaders: parseLeaders()
      });
    } catch (e) {
      // eslint-disable-next-line no-console
      console.error('ContactPageInfo: failed to load metadata', e);
      this.setState({ loading: false, data: { leaders: [] } });
    }
  }

  private _renderValueRow(iconName: string, value: string, href?: string): JSX.Element {
    return (
      <div className={styles.iconLine}>
        <Icon iconName={iconName} className={styles.icon} />
        {href ? (
          <a className={styles.valueLink} href={href}>
            {escape(value)}
          </a>
        ) : (
          <span className={styles.valueText}>{escape(value)}</span>
        )}
      </div>
    );
  }

  private _getLeaderPhotoUrl(email?: string): string | undefined {
    const e = this._trim(email);
    if (!e) return undefined;
    // OOTB SharePoint user photo endpoint
    return `${this.props.webAbsoluteUrl}/_layouts/15/userphoto.aspx?size=S&accountname=${encodeURIComponent(e)}`;
  }

  public render(): React.ReactElement<IContactPageInfoProps> {
    const { hasTeamsContext } = this.props;
    const { loading, data } = this.state;
    const hasAny =
      !!data.phone ||
      !!data.tollFree ||
      !!data.fax ||
      !!data.email ||
      !!data.address ||
      !!data.hours ||
      data.leaders.length > 0;

    return (
      <section className={`${styles.contactPageInfo} ${hasTeamsContext ? styles.teams : ''}`}>
        <div className={styles.card}>
          {loading && <div className={styles.loading}>Loading contact info...</div>}
          {!loading && !hasAny && <div className={styles.empty}>No contact metadata is set for this page.</div>}
          <div className={styles.fields}>
            {!loading && !!data.phone && (
              <div className={styles.field}>
                <div className={styles.fieldLabel}>Phone</div>
                {this._renderValueRow('Phone', data.phone, `tel:${data.phone}`)}
              </div>
            )}

            {!loading && !!data.tollFree && (
              <div className={styles.field}>
                <div className={styles.fieldLabel}>Toll-free</div>
                {this._renderValueRow('Phone', data.tollFree, `tel:${data.tollFree}`)}
              </div>
            )}

            {!loading && !!data.fax && (
              <div className={styles.field}>
                <div className={styles.fieldLabel}>Fax</div>
                {this._renderValueRow('Fax', data.fax)}
              </div>
            )}

            {!loading && !!data.email && (
              <div className={styles.field}>
                <div className={styles.fieldLabel}>Email</div>
                {this._renderValueRow('Mail', data.email, `mailto:${data.email}`)}
              </div>
            )}

            {!loading && !!data.address && (
              <div className={styles.field}>
                <div className={styles.fieldLabel}>Address</div>
                {this._renderValueRow('MapPin', data.address)}
              </div>
            )}

            {!loading && !!data.hours && (
              <div className={styles.field}>
                <div className={styles.fieldLabel}>Hours</div>
                {this._renderValueRow('Clock', data.hours)}
              </div>
            )}

            {!loading && data.leaders.length > 0 && (
              <div className={styles.field}>
                <div className={styles.fieldLabel}>Leaders</div>
                <div className={styles.leadersValue}>
                  {data.leaders.map((leader) => {
                    const profileUrl = leader.id
                      ? `${this.props.webAbsoluteUrl}/_layouts/15/userdisp.aspx?ID=${leader.id}`
                      : undefined;
                    const photoUrl = this._getLeaderPhotoUrl(leader.email);
                    return (
                      <div className={styles.leaderPersonaRow} key={`${leader.id || 'noid'}-${leader.title}`}>
                        {profileUrl ? (
                          <a className={styles.personaLink} href={profileUrl} target="_blank" rel="noreferrer">
                            <Persona
                              text={escape(leader.title)}
                              imageUrl={photoUrl}
                              size={PersonaSize.size24}
                              hidePersonaDetails={false}
                              className={styles.leaderPersona}
                            />
                          </a>
                        ) : (
                          <Persona
                            text={escape(leader.title)}
                            imageUrl={photoUrl}
                            size={PersonaSize.size24}
                            hidePersonaDetails={false}
                            className={styles.leaderPersona}
                          />
                        )}
                      </div>
                    );
                  })}
                </div>
              </div>
            )}
          </div>
        </div>
      </section>
    );
  }
}
