import * as React from 'react';
import { useEffect, useState, useCallback, useRef } from 'react';
import ReactDOM from 'react-dom';
import styles from './DstCatalogue.module.scss';
import type { IDstCatalogueProps } from './IDstCatalogueProps';
import type { ITermOption } from './ITermOption';
import { SPHttpClient } from '@microsoft/sp-http';

const TITLE_AZ_OPTIONS: ITermOption[] = [
  { label: 'All', value: 'All' },
  { label: '#0-9', value: '#0-9' },
  ...'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split('').map((letter) => ({ label: letter, value: letter }))
];

const RELEASED_REVISED_OPTIONS: ITermOption[] = [
  { label: 'Released date', value: 'Released' },
  { label: 'Revised date', value: 'Revised' }
];

interface IFilterDropdownProps {
  label: string;
  options: ITermOption[];
  selectedValue: string;
  onSelect: (value: string) => void;
  disabled?: boolean;
}

const FilterDropdown: React.FC<IFilterDropdownProps> = ({
  label,
  options,
  selectedValue,
  onSelect,
  disabled = false
}) => {
  const [isOpen, setIsOpen] = useState(false);
  const [listPosition, setListPosition] = useState<{ top: number; left: number; width: number } | null>(null);
  const triggerRef = useRef<HTMLButtonElement>(null);
  const listRef = useRef<HTMLDivElement>(null);

  const updateListPosition = useCallback((): void => {
    if (triggerRef.current) {
      const rect = triggerRef.current.getBoundingClientRect();
      setListPosition({
        top: rect.bottom + 2,
        left: rect.left,
        width: rect.width
      });
    }
  }, []);

  const handleTriggerClick = useCallback((): void => {
    if (disabled) return;
    if (!isOpen) {
      updateListPosition();
    } else {
      setListPosition(null);
    }
    setIsOpen(!isOpen);
  }, [disabled, isOpen, updateListPosition]);

  useEffect(() => {
    const handleClickOutside = (event: MouseEvent): void => {
      const target = event.target as Node;
      if (
        listRef.current?.contains(target) ||
        triggerRef.current?.contains(target)
      ) {
        return;
      }
      setIsOpen(false);
      setListPosition(null);
    };
    document.addEventListener('mousedown', handleClickOutside);
    return () => document.removeEventListener('mousedown', handleClickOutside);
  }, []);

  const displayValue = selectedValue || label;
  const showList = isOpen && options.length > 0;

  const listContent =
    showList &&
    listPosition &&
    ReactDOM.createPortal(
      <div
        ref={listRef}
        className={styles.filterDropdownList}
        role="listbox"
        style={{
          position: 'fixed',
          top: listPosition.top,
          left: listPosition.left,
          width: listPosition.width,
          minWidth: listPosition.width
        }}
      >
        <div className={styles.filterDropdownListHeader} role="presentation">
          {label}
        </div>
        {options.map((opt) => (
          <button
            type="button"
            key={opt.value}
            className={styles.filterDropdownListItem}
            role="option"
            aria-selected={opt.value === selectedValue}
            onClick={() => {
              onSelect(opt.value);
              setIsOpen(false);
              setListPosition(null);
            }}
          >
            {opt.label}
          </button>
        ))}
      </div>,
      document.body
    );

  return (
    <div className={styles.filterDropdown}>
      <button
        ref={triggerRef}
        type="button"
        className={styles.filterDropdownTrigger}
        onClick={handleTriggerClick}
        disabled={disabled}
        aria-expanded={isOpen}
        aria-haspopup="listbox"
      >
        <span className={styles.filterDropdownTriggerText}>{displayValue}</span>
        <span className={styles.filterDropdownChevron} aria-hidden>
          ▼
        </span>
      </button>
      {listContent}
    </div>
  );
};

/** Default browse page URL when not configured */
const DEFAULT_BROWSE_URL = 'https://pulse/clinical/dst/Pages/browse.aspx';

const DstCatalogueInner: React.FC<IDstCatalogueProps> = (props) => {
  const {
    browsePageUrl,
    typeTermSetId,
    programTermSetId,
    spHttpClient,
    webAbsoluteUrl
  } = props;

  const [typeOptions, setTypeOptions] = useState<ITermOption[]>([]);
  const [programOptions, setProgramOptions] = useState<ITermOption[]>([]);
  const [selectedTitle, setSelectedTitle] = useState<string>('');
  const [selectedType, setSelectedType] = useState<string>('');
  const [selectedProgram, setSelectedProgram] = useState<string>('');
  const [selectedReleasedOrRevised, setSelectedReleasedOrRevised] = useState<string>('');

  const fetchTerms = useCallback(
    async (termSetId: string): Promise<ITermOption[]> => {
      if (!termSetId.trim() || !spHttpClient) return [];
      const url = `${webAbsoluteUrl}/_api/v2.1/termStore/sets/${termSetId.trim()}/children`;
      try {
        const response = await spHttpClient.get(url, SPHttpClient.configurations.v1, {
          headers: { Accept: 'application/json' }
        });
        if (!response.ok) return [];
        const data = await response.json();
        const terms = data.value as Array<{ id: string; labels: Array<{ name: string }> }>;
        return (terms || []).map((t) => {
          const name = t.labels?.[0]?.name ?? t.id;
          return { label: name, value: name };
        });
      } catch {
        return [];
      }
    },
    [spHttpClient, webAbsoluteUrl]
  );

  useEffect(() => {
    if (typeTermSetId.trim()) {
      fetchTerms(typeTermSetId).then(setTypeOptions).catch(() => setTypeOptions([]));
    } else {
      setTypeOptions([]);
    }
  }, [typeTermSetId, fetchTerms]);

  useEffect(() => {
    if (programTermSetId.trim()) {
      fetchTerms(programTermSetId).then(setProgramOptions).catch(() => setProgramOptions([]));
    } else {
      setProgramOptions([]);
    }
  }, [programTermSetId, fetchTerms]);
  const buildRedirectUrl = useCallback(
    (filterField: string | null, filterValue: string | null): string => {
      const base = (browsePageUrl || '').trim() || DEFAULT_BROWSE_URL;
      if (!filterField || !filterValue) return base;
      const params = new URLSearchParams();
      params.set('FilterField1', filterField);
      params.set('FilterValue1', filterValue);
      const separator = base.includes('?') ? '&' : '?';
      return `${base}${separator}${params.toString()}`;
    },
    [browsePageUrl]
  );

  const handleTitleSelect = useCallback(
    (value: string) => {
      setSelectedTitle(value);
      const url =
        value === 'All'
          ? buildRedirectUrl(null, null)
          : buildRedirectUrl('FirstLetter', value);
      window.location.href = url;
    },
    [buildRedirectUrl]
  );

  const handleTypeSelect = useCallback(
    (value: string) => {
      setSelectedType(value);
      const url = buildRedirectUrl('DSTType', value);
      window.location.href = url;
    },
    [buildRedirectUrl]
  );

  const handleProgramSelect = useCallback(
    (value: string) => {
      setSelectedProgram(value);
      const url = buildRedirectUrl('Impacted', value);
      window.location.href = url;
    },
    [buildRedirectUrl]
  );

  const handleReleasedOrRevisedSelect = useCallback(
    (value: string) => {
      setSelectedReleasedOrRevised(value);
      const url = buildRedirectUrl(null, null);
      window.location.href = url;
    },
    [buildRedirectUrl]
  );

  return (
    <section className={styles.dstCatalogue}>
      {props.webPartTitle && (
        <h2 className={styles.webPartTitle}>{props.webPartTitle}</h2>
      )}
      <div className={styles.filterSection}>
        <FilterDropdown
          label="By Program/Network/Profession"
          options={programOptions}
          selectedValue={selectedProgram}
          onSelect={(v) => handleProgramSelect(v)}
          disabled={programOptions.length === 0}
        />
        <FilterDropdown
          label="By Type"
          options={typeOptions}
          selectedValue={selectedType}
          onSelect={(v) => handleTypeSelect(v)}
          disabled={typeOptions.length === 0}
        />
        <FilterDropdown
          label="By released or revised date"
          options={RELEASED_REVISED_OPTIONS}
          selectedValue={selectedReleasedOrRevised}
          onSelect={(v) => handleReleasedOrRevisedSelect(v)}
        />
        <FilterDropdown
          label="By Title A-Z"
          options={TITLE_AZ_OPTIONS}
          selectedValue={selectedTitle}
          onSelect={(v) => handleTitleSelect(v)}
        />
      </div>
    </section>
  );
};

export default class DstCatalogue extends React.Component<IDstCatalogueProps> {
  public render(): React.ReactElement<IDstCatalogueProps> {
    return <DstCatalogueInner {...this.props} />;
  }
}
