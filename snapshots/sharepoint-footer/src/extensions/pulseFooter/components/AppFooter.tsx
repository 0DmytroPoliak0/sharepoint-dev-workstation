import * as React from 'react';
import styles from './AppFooter.module.scss';
import { assertFooterData, cloneFooterData, FooterData, isSafeFooterUrl } from './footerData';
export type { FooterLink, FooterSection, FooterData } from './footerData';

export interface AppFooterProps {
  data?: FooterData;
  loadError?: string;
  logoUrl?: string;
  logoLabel?: string;
  canEdit?: boolean;
  onSave?: (d: FooterData) => Promise<void>;
}

const cx = styles;

export const AppFooter: React.FC<AppFooterProps> = ({
  data, logoUrl, logoLabel, canEdit, onSave, loadError
}) => {
  // Use only live data; no defaults
  const sections = React.useMemo(() => data?.sections ?? [], [data]);

  const mountedRef = React.useRef<boolean>(true);
  React.useEffect(() => () => { mountedRef.current = false; }, []);

  const [edit, setEdit] = React.useState<boolean>(false);
  const [saveError, setSaveError] = React.useState<string>('');
  const [isSaving, setIsSaving] = React.useState<boolean>(false);
  const savingRef = React.useRef<boolean>(false);
  const [logoFailed, setLogoFailed] = React.useState<boolean>(false);
  React.useEffect(() => {
    setLogoFailed(false);
  }, [logoUrl]);
  const [draft, setDraft] = React.useState<FooterData>({ sections: [] });
  const year = React.useMemo(() => new Date().getFullYear(), []);

  // Permission changes must not leave editing controls available.
  React.useEffect(() => {
    if (!canEdit) setEdit(false);
  }, [canEdit]);

  const toggleEdit = (): void => {
    if (isSaving) return;
    setSaveError('');
    // Snapshot once on entry, not on every incoming data reference. Otherwise a
    // background render can replace an editor's unsaved changes.
    if (!edit) setDraft(cloneFooterData({ sections }));
    setEdit(value => !value);
  };

  const move = <T,>(arr: T[], index: number, delta: number): T[] => {
    const next = arr.slice();
    const t = index + delta;
    if (t < 0 || t >= next.length) return next;
    const [item] = next.splice(index, 1);
    next.splice(t, 0, item);
    return next;
  };

  const save = async (): Promise<void> => {
    if (savingRef.current) return;

    savingRef.current = true;
    setIsSaving(true);
    setSaveError('');

    try {
      if (!onSave) {
        throw new Error('Saving is unavailable.');
      }

      const snapshot = cloneFooterData(draft);
      assertFooterData(snapshot);

      await onSave(snapshot);
      if (mountedRef.current) setEdit(false);
    } catch (error) {
      if (mountedRef.current) setSaveError(
        error instanceof Error && error.message.startsWith('Footer sections') ? error.message :
        'The footer could not be saved. Your changes are still here. ' +
        'Check your connection and permission to edit the footer file, then try again.'
      );
    } finally {
      // This invocation acquired the guard before awaiting; other saves return while it is held.
      // eslint-disable-next-line require-atomic-updates
      savingRef.current = false;
      if (mountedRef.current) setIsSaving(false);
    }
  };

  return (
    <div
      className={edit ? `${cx.footer} ${cx.isEdit}` : cx.footer}
      role="contentinfo"
      aria-label="Pulse footer"
      data-app-footer-root=""
    >
      {loadError && <div role="alert" className={cx.loadError}>{loadError}</div>}
      {data && (
        <div className={cx.content}>
          <div className={cx.contentInner}>
          {canEdit && (
            <div className={cx.toolbar}>
              <button type="button" className={`${cx.btn} ${cx.btnIcon}`}
                title={edit ? 'Exit edit' : 'Edit footer'}
                aria-label={edit ? 'Exit edit' : 'Edit footer'}
                aria-pressed={edit} onClick={toggleEdit} disabled={isSaving}>✎</button>
            </div>
          )}
          <div className={cx.sectionsGrid}>
            {(edit ? draft.sections : sections).map((section, secIdx) => (
                  <div key={section.id} className={`${cx.section} ${edit ? cx.sectionEdit : ''}`}>
                    <div className={cx.sectionHeader}>
                      <div className={cx.sectionLeft}>
                        {edit && (
                          <div className={cx.iconGroup}>
                            <button type="button"
                              className={cx.btnIconOnly}
                              title="Delete section"
                              disabled={isSaving}
                              onClick={() => setDraft(d => ({ sections: d.sections.filter((_, i) => i !== secIdx) }))}
                            >🗑</button>
                            <button type="button" title="Move section up"
                              className={cx.btnIconOnly}
                              disabled={isSaving || secIdx === 0}
                              onClick={() => setDraft(d => ({ sections: move(d.sections, secIdx, -1) }))}
                            >▲</button>
                            <button type="button" title="Move section down"
                              className={cx.btnIconOnly}
                              disabled={isSaving || secIdx === (draft.sections.length - 1)}
                              onClick={() => setDraft(d => ({ sections: move(d.sections, secIdx, +1) }))}
                            >▼</button>
                            <button type="button"
                              className={cx.btnIconOnly}
                              title="Rename section"
                              disabled={isSaving}
                              onClick={() => {
                                const name = prompt('Section name:', section.title);
                                if (name && name.trim()) {
                                  const copy = cloneFooterData(draft);
                                  copy.sections[secIdx] = { ...copy.sections[secIdx], title: name.trim() };
                                  setDraft(copy);
                                }
                              }}
                            >✎</button>
                          </div>
                        )}
                        <div className={cx.sectionTitle}>
                          {edit ? (
                            <button type="button" title="Rename section"
                              className={`${cx.btn} ${cx.btnTextOnly} ${cx.linkTextBtn}`}
                              disabled={isSaving}
                              onClick={() => {
                                const name = prompt('Section name:', section.title);
                                if (name && name.trim()) {
                                  const copy = cloneFooterData(draft);
                                  copy.sections[secIdx] = { ...copy.sections[secIdx], title: name.trim() };
                                  setDraft(copy);
                                }
                              }}
                            >
                              {section.title}
                            </button>
                          ) : (
                            section.title
                          )}
                        </div>
                      </div>
                    </div>
                      <ul className={cx.links}>
                        {section.links.map((l, li) => (
                          <li key={l.id} className={cx.linkItem}>
                            {edit ? (
                              <div className={cx.linkRow}>
                                <div className={cx.iconGroup}>
                                  <button type="button"
                                    className={cx.btnIconOnly}
                                    title="Delete link"
                                    onClick={() => setDraft(d => {
                                      const copy = cloneFooterData(d);
                                      copy.sections[secIdx] = {
                                        ...copy.sections[secIdx],
                                        links: copy.sections[secIdx].links.filter((_, i) => i !== li)
                                      };
                                      return copy;
                                    })}
                                    disabled={isSaving}
                                  >🗑</button>
                                  <button type="button" title="Move link up"
                                    className={cx.btnIconOnly}
                                    disabled={isSaving || li === 0}
                                    onClick={() => setDraft(d => {
                                      const copy = cloneFooterData(d);
                                      copy.sections[secIdx] = {
                                        ...copy.sections[secIdx],
                                        links: move(copy.sections[secIdx].links, li, -1)
                                      };
                                      return copy;
                                    })}
                                  >▲</button>
                                  <button type="button" title="Move link down"
                                    className={cx.btnIconOnly}
                                    disabled={isSaving || li === section.links.length - 1}
                                    onClick={() => setDraft(d => {
                                      const copy = cloneFooterData(d);
                                      copy.sections[secIdx] = {
                                        ...copy.sections[secIdx],
                                        links: move(copy.sections[secIdx].links, li, +1)
                                      };
                                      return copy;
                                    })}
                                  >▼</button>
                                  <button type="button"
                                    className={cx.btnIconOnly}
                                    title="Edit link"
                                    onClick={() => {
                                      const text = prompt('Link text:', l.text) ?? l.text;
                                      const url = prompt('Link URL:', l.url) ?? l.url;
                                      const copy = cloneFooterData(draft);
                                      const links = copy.sections[secIdx].links.slice();
                                      links[li] = { ...links[li], text, url };
                                      copy.sections[secIdx] = { ...copy.sections[secIdx], links };
                                      setDraft(copy);
                                    }}
                                    disabled={isSaving}
                                  >✎</button>
                                </div>
                                <button type="button"
                                  className={`${cx.btn} ${cx.btnTextOnly} ${cx.linkTextBtn}`}
                                  title="Edit link"
                                  onClick={() => {
                                    const text = prompt('Link text:', l.text) ?? l.text;
                                    const url = prompt('Link URL:', l.url) ?? l.url;
                                    const copy = cloneFooterData(draft);
                                    const links = copy.sections[secIdx].links.slice();
                                    links[li] = { ...links[li], text, url };
                                    copy.sections[secIdx] = { ...copy.sections[secIdx], links };
                                    setDraft(copy);
                                  }}
                                  disabled={isSaving}
                                >
                                  {l.text}
                                </button>
                              </div>
                            ) : (
                              <a className={cx.link} href={isSafeFooterUrl(l.url) ? l.url : undefined} target="_blank" rel="noopener noreferrer">
                                {l.text}
                              </a>
                            )}
                          </li>
                        ))}
                        {edit && (
                          <li>
                            <div className={cx.addLinkRow}>
                              <div className={cx.iconSpacer} />
                              <button type="button"
                                className={cx.btn}
                                disabled={isSaving}
                                onClick={() => {
                                  const text = prompt('Link text:');
                                  const url = prompt('Link URL:');
                                  if (text && url) {
                                    setDraft(d => {
                                      const copy = cloneFooterData(d);
                                      const links = copy.sections[secIdx].links.slice();
                                      links.push({ id: `l-${Math.random().toString(36).slice(2)}`, text: text.trim(), url: url.trim() });
                                      copy.sections[secIdx] = { ...copy.sections[secIdx], links };
                                      return copy;
                                    });
                                  }
                                }}
                              >
                                <span className={cx.btnInlineIcon}>＋</span> Add link
                              </button>
                            </div>
                          </li>
                        )}
                      </ul>
                  </div>
              ))}
          </div>
          {edit && (
            <div className={cx.actionsBar} style={{ marginTop: 12 }}>
            {saveError && (
              <div role="alert">{saveError}</div>
            )}
              <button type="button" disabled={isSaving} className={cx.btn} onClick={() => {
                const name = prompt('New section name:');
                if (name && name.trim()) {
                  setDraft(d => ({ sections: d.sections.concat([{ id: `s-${Math.random().toString(36).slice(2)}`, title: name.trim(), links: [] }]) }));
                }
              }}><span className={cx.btnInlineIcon}>＋</span> Add section</button>
              <button type="button" className={cx.btn} onClick={save} disabled={isSaving}>
                {/* White disk SVG to ensure consistent color */}
                <svg width="14" height="14" viewBox="0 0 24 24" aria-hidden="true" focusable="false" style={{ marginRight: 6, display: 'inline-block', verticalAlign: 'middle' }}>
                  <path fill="#ffffff" d="M17,3H5A2,2 0 0,0 3,5V19A2,2 0 0,0 5,21H19A2,2 0 0,0 21,19V7L17,3M12,19A3,3 0 0,1 9,16A3,3 0 0,1 12,13A3,3 0 0,1 15,16A3,3 0 0,1 12,19M6,8V5H16V8H6Z"/>
                </svg>
                {isSaving ? 'Saving…' : 'Save'}
              </button>
              <button type="button" disabled={isSaving} className={cx.btn} onClick={() => setEdit(false)}><span className={cx.btnInlineIcon}>✖</span> Cancel</button>
            </div>
          )}
          </div>
        </div>
      )}

      {logoUrl && !logoFailed && (
        <div className={cx.logoCenter}>
          <div className={cx.logoInner}>
            <img
              className={cx.logo}
              src={logoUrl}
              alt={logoLabel || 'Pulse'}
              onError={() => setLogoFailed(true)}
            />
          </div>
        </div>
      )}
      <div className={cx.bottom}>
        <div className={cx.bottomInner}>
          <div className={cx.separator}>
            <div className={cx.sepLine} />
            <div className={cx.copy}>© {year} Fraser Health</div>
            <div className={cx.sepLine} />
          </div>
        </div>
      </div>
    </div>
  );
};
