import * as React from 'react';
import styles from './AppFooter.module.scss';

export interface FooterLink {
  id: string;
  text: string;
  url: string;
}

export interface FooterSection {
  id: string;
  title: string;
  links: FooterLink[];
}

export interface FooterData {
  sections: FooterSection[];
}

export interface AppFooterProps {
  data?: FooterData;
  logoUrl?: string;
  logoLabel?: string; // currently unused
  canEdit?: boolean;
  onSave?: (d: FooterData) => Promise<void>;
}

type ViewMode = 'desktop' | 'tablet' | 'phone';
const cx: any = styles;

export const AppFooter: React.FC<AppFooterProps> = ({ data, logoUrl, logoLabel, canEdit, onSave }) => {
  // Use only live data; no defaults
  const sections = React.useMemo(() => data?.sections ?? [], [data]);

  const [footerExpanded, setFooterExpanded] = React.useState<boolean>(true);
  const [sectionExpandedById, setSectionExpandedById] = React.useState<Record<string, boolean>>({});
  const [viewMode, setViewMode] = React.useState<ViewMode>('desktop');
  const modeRef = React.useRef<ViewMode>('desktop');

  // Breakpoints and default behavior
  React.useEffect(() => {
    const compute = (): ViewMode => {
      const w = window.innerWidth || document.documentElement.clientWidth || 1200;
      if (w >= 1024) return 'desktop';
      if (w >= 600) return 'tablet';
      return 'phone';
    };
    const init = compute();
    modeRef.current = init;
    setViewMode(init);
    const onResize = () => {
      const next = compute();
      if (next !== modeRef.current) {
        modeRef.current = next;
        setViewMode(next);
      }
    };
    window.addEventListener('resize', onResize);
    return () => window.removeEventListener('resize', onResize);
    // Run once on mount; subsequent updates handled by resize listener
  }, []);

  // Apply expansion defaults whenever view mode or data changes
  React.useEffect(() => {
    const map: Record<string, boolean> = {};
    if (viewMode === 'desktop') {
      setFooterExpanded(true);
      sections.forEach(s => (map[s.id] = true));
    } else if (viewMode === 'tablet') {
      setFooterExpanded(false);
      sections.forEach(s => (map[s.id] = true));
    } else {
      setFooterExpanded(false);
      sections.forEach(s => (map[s.id] = false));
    }
    setSectionExpandedById(map);
  }, [viewMode, sections]);

  const chevron = (expanded: boolean) => (expanded ? '▾' : '▸');
  const [edit, setEdit] = React.useState<boolean>(false);
  const [draft, setDraft] = React.useState<FooterData>({ sections: [] });
  const year = React.useMemo(() => new Date().getFullYear(), []);

  // When entering edit, take a snapshot
  React.useEffect(() => {
    if (edit) {
      setDraft({ sections: sections.map(s => ({ id: s.id, title: s.title, links: s.links.map(l => ({ ...l })) })) });
    }
  }, [edit, sections]);

  const move = <T,>(arr: T[], index: number, delta: number): T[] => {
    const next = arr.slice();
    const t = index + delta;
    if (t < 0 || t >= next.length) return next;
    const [item] = next.splice(index, 1);
    next.splice(t, 0, item);
    return next;
  };

  const save = async () => {
    if (!onSave) return;
    await onSave(draft);
    setEdit(false);
  };

  const scrollToBottom = (smooth: boolean = true) => {
    if (typeof window === 'undefined') return;
    const el = document.scrollingElement || document.documentElement || document.body;
    const top = el ? el.scrollHeight : document.body.scrollHeight;
    window.scrollTo({ top, behavior: smooth ? 'smooth' : 'auto' });
  };

  return (
    <div
      className={[
        cx['footer'],
        edit ? cx['isEdit'] : '',
        !footerExpanded ? cx['isCollapsed'] : ''
      ].filter(Boolean).join(' ')}
      role="contentinfo"
      data-app-footer-root=""
    >
      {/* Top-right actions outside inner container (absolute within footer) */}
      {footerExpanded && (
        <>
          <button
            className={`${cx['btn']} ${cx['btnIcon']} ${cx['collapseTop']}`}
            aria-expanded={footerExpanded}
            title="Collapse footer"
            onClick={() => setFooterExpanded(false)}
          >
            {chevron(true)}
          </button>
          {canEdit && (
            <button
              className={`${cx['btn']} ${cx['btnIcon']} ${cx['editTop']}`}
              title={edit ? 'Exit edit' : 'Edit footer'}
              onClick={() => setEdit(v => !v)}
            >
              ✎
            </button>
          )}
        </>
      )}
      {/* Expanded content */}
      {footerExpanded && (
        <div className={cx['content']}>
          <div className={cx['contentInner']}>
          <div className={cx['sectionsGrid']}>
            {(edit ? draft.sections : sections).map((section, secIdx) => {
              const expanded = true; // sections are always expanded (no per-section collapse)
                return (
                  <div key={section.id} className={`${cx['section']} ${edit ? cx['sectionEdit'] : ''}`}>
                    <div className={cx['sectionHeader']}>
                      <div className={cx['sectionLeft']}>
                        {edit && (
                          <div className={cx['iconGroup']}>
                            <button
                              className={cx['btnIconOnly']}
                              title="Delete section"
                              onClick={() => setDraft(d => ({ sections: d.sections.filter((_, i) => i !== secIdx) }))}
                            >🗑</button>
                            <button
                              className={cx['btnIconOnly']}
                              disabled={secIdx === 0}
                              onClick={() => setDraft(d => ({ sections: move(d.sections, secIdx, -1) }))}
                            >▲</button>
                            <button
                              className={cx['btnIconOnly']}
                              disabled={secIdx === (draft.sections.length - 1)}
                              onClick={() => setDraft(d => ({ sections: move(d.sections, secIdx, +1) }))}
                            >▼</button>
                            <button
                              className={cx['btnIconOnly']}
                              title="Rename section"
                              onClick={() => {
                                const name = prompt('Section name:', section.title);
                                if (name && name.trim()) {
                                  const copy = { ...draft };
                                  copy.sections[secIdx] = { ...copy.sections[secIdx], title: name.trim() };
                                  setDraft(copy);
                                }
                              }}
                            >✎</button>
                          </div>
                        )}
                        <div className={cx['sectionTitle']}>
                          {edit ? (
                            <button
                              className={`${cx['btn']} ${cx['btnTextOnly']} ${cx['linkTextBtn']}`}
                              onClick={() => {
                                const name = prompt('Section name:', section.title);
                                if (name && name.trim()) {
                                  const copy = { ...draft };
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
                    {expanded && (
                      <ul className={cx['links']}>
                        {section.links.map((l, li) => (
                          <li key={l.id} className={cx['linkItem']}>
                            {edit ? (
                              <div className={cx['linkRow']}>
                                <div className={cx['iconGroup']}>
                                  <button
                                    className={cx['btnIconOnly']}
                                    title="Delete link"
                                    onClick={() => setDraft(d => {
                                      const copy = { ...d };
                                      copy.sections[secIdx] = {
                                        ...copy.sections[secIdx],
                                        links: copy.sections[secIdx].links.filter((_, i) => i !== li)
                                      };
                                      return copy;
                                    })}
                                  >🗑</button>
                                  <button
                                    className={cx['btnIconOnly']}
                                    disabled={li === 0}
                                    onClick={() => setDraft(d => {
                                      const copy = { ...d };
                                      copy.sections[secIdx] = {
                                        ...copy.sections[secIdx],
                                        links: move(copy.sections[secIdx].links, li, -1)
                                      };
                                      return copy;
                                    })}
                                  >▲</button>
                                  <button
                                    className={cx['btnIconOnly']}
                                    disabled={li === section.links.length - 1}
                                    onClick={() => setDraft(d => {
                                      const copy = { ...d };
                                      copy.sections[secIdx] = {
                                        ...copy.sections[secIdx],
                                        links: move(copy.sections[secIdx].links, li, +1)
                                      };
                                      return copy;
                                    })}
                                  >▼</button>
                                  <button
                                    className={cx['btnIconOnly']}
                                    title="Edit link"
                                    onClick={() => {
                                      const text = prompt('Link text:', l.text) ?? l.text;
                                      const url = prompt('Link URL:', l.url) ?? l.url;
                                      const copy = { ...draft };
                                      const links = copy.sections[secIdx].links.slice();
                                      links[li] = { ...links[li], text, url };
                                      copy.sections[secIdx] = { ...copy.sections[secIdx], links };
                                      setDraft(copy);
                                    }}
                                  >✎</button>
                                </div>
                                <button
                                  className={`${cx['btn']} ${cx['btnTextOnly']} ${cx['linkTextBtn']}`}
                                  title="Edit link"
                                  onClick={() => {
                                    const text = prompt('Link text:', l.text) ?? l.text;
                                    const url = prompt('Link URL:', l.url) ?? l.url;
                                    const copy = { ...draft };
                                    const links = copy.sections[secIdx].links.slice();
                                    links[li] = { ...links[li], text, url };
                                    copy.sections[secIdx] = { ...copy.sections[secIdx], links };
                                    setDraft(copy);
                                  }}
                                >
                                  {l.text}
                                </button>
                              </div>
                            ) : (
                              <a className={cx['link']} href={l.url} target="_blank" rel="noopener noreferrer">
                                {l.text}
                              </a>
                            )}
                          </li>
                        ))}
                        {edit && (
                          <li>
                            <div className={cx['addLinkRow']}>
                              <div className={cx['iconSpacer']} />
                              <button
                                className={cx['btn']}
                                onClick={() => {
                                  const text = prompt('Link text:');
                                  const url = prompt('Link URL:');
                                  if (text && url) {
                                    setDraft(d => {
                                      const copy = { ...d };
                                      const links = copy.sections[secIdx].links.slice();
                                      links.push({ id: `l-${Math.random().toString(36).slice(2)}`, text: text.trim(), url: url.trim() });
                                      copy.sections[secIdx] = { ...copy.sections[secIdx], links };
                                      return copy;
                                    });
                                  }
                                }}
                              >
                                <span className={cx['btnInlineIcon']}>＋</span> Add link
                              </button>
                            </div>
                          </li>
                        )}
                      </ul>
                    )}
                  </div>
                );
              })}
          </div>
          {edit && (
            <div className={cx['actionsBar']} style={{ marginTop: 12 }}>
              <button className={cx['btn']} onClick={() => {
                const name = prompt('New section name:');
                if (name && name.trim()) {
                  setDraft(d => ({ sections: d.sections.concat([{ id: `s-${Math.random().toString(36).slice(2)}`, title: name.trim(), links: [] }]) }));
                }
              }}><span className={cx['btnInlineIcon']}>＋</span> Add section</button>
              <button className={cx['btn']} onClick={save}>
                {/* White disk SVG to ensure consistent color */}
                <svg width="14" height="14" viewBox="0 0 24 24" aria-hidden="true" focusable="false" style={{ marginRight: 6, display: 'inline-block', verticalAlign: 'middle' }}>
                  <path fill="#ffffff" d="M17,3H5A2,2 0 0,0 3,5V19A2,2 0 0,0 5,21H19A2,2 0 0,0 21,19V7L17,3M12,19A3,3 0 0,1 9,16A3,3 0 0,1 12,13A3,3 0 0,1 15,16A3,3 0 0,1 12,19M6,8V5H16V8H6Z"/>
                </svg>
                Save
              </button>
              <button className={cx['btn']} onClick={() => setEdit(false)}><span className={cx['btnInlineIcon']}>✖</span> Cancel</button>
            </div>
          )}
          </div>
        </div>
      )}

      {/* Logo centered below sections (only when expanded) */}
      {footerExpanded && logoUrl && (
        <div className={cx['logoCenter']}>
          <div className={cx['logoInner']}>
            <img className={cx['logo']} src={logoUrl} alt="Logo" />
          </div>
        </div>
      )}

      {/* Bottom separator and copyright; when collapsed, show expand chevron at far right */}
      <div className={cx['bottom']}>
        <div className={cx['bottomInner']}>
          <div className={cx['separator']}>
            <div className={cx['sepLine']} />
            <div className={cx['copy']}>© {year} Fraser Health</div>
            <div className={cx['sepLine']} />
          </div>
        </div>
        {!footerExpanded && (
          <button
            className={`${cx['btn']} ${cx['btnIcon']} ${cx['expandBottom']}`}
            aria-expanded={footerExpanded}
            title="Expand footer"
            onClick={() => {
              setFooterExpanded(true);
              // Scroll after state update/layout; use rAF to wait a frame
              requestAnimationFrame(() => scrollToBottom(true));
            }}
          >
            {chevron(false)}
          </button>
        )}
      </div>
    </div>
  );
};

