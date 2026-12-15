import * as React from 'react';
import { AppFooter as InternalAppFooter } from './AppFooter';

// Types mirrored for compatibility with previous imports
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

export interface FooterProps {
  data?: FooterData;
  logoUrl?: string;
  logoLabel?: string;
}

// Backwards-compatible wrapper around current AppFooter
export const Footer: React.FC<FooterProps> = (props) => {
  return <InternalAppFooter {...props} />;
};
