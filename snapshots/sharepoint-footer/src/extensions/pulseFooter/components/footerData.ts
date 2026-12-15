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

// Ordinary web, relative, email and telephone links are supported. Never allow
// script/data/file URLs from an edited or externally modified JSON file.
export const isSafeFooterUrl = (value: string): boolean => {
  if (!value.trim()) return false;
  for (let index = 0; index < value.length; index++) {
    const code = value.charCodeAt(index);
    if (code < 32 || code === 127) return false;
  }
  try {
    const url = new URL(value, 'https://footer.invalid/');
    return ['https:', 'http:', 'mailto:', 'tel:'].indexOf(url.protocol) !== -1 &&
      !url.username && !url.password;
  } catch {
    return false;
  }
};

export const cloneFooterData = (data: FooterData): FooterData => ({
  sections: data.sections.map(section => ({
    ...section,
    links: section.links.map(link => ({ ...link }))
  }))
});

export function assertFooterData(value: unknown): asserts value is FooterData {
  const data = value as FooterData | undefined;
  const sectionIds = new Set<string>();
  if (!data || !Array.isArray(data.sections) || !data.sections.every(section => {
    if (!section || typeof section.id !== 'string' || !section.id.trim() ||
      sectionIds.has(section.id) || typeof section.title !== 'string' ||
      !section.title.trim() || !Array.isArray(section.links)) return false;
    sectionIds.add(section.id);
    const linkIds = new Set<string>();
    return section.links.every(link => {
      if (!link || typeof link.id !== 'string' || !link.id.trim() ||
        linkIds.has(link.id) || typeof link.text !== 'string' || !link.text.trim() ||
        typeof link.url !== 'string' || !isSafeFooterUrl(link.url)) return false;
      linkIds.add(link.id);
      return true;
    });
  })) {
    throw new Error('Footer sections and links need unique IDs, non-empty labels and valid web, email or phone URLs.');
  }
}
