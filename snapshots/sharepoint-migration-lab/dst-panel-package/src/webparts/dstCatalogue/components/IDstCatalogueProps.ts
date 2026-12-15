import type { SPHttpClient } from '@microsoft/sp-http';

export interface IDstCatalogueProps {
  description: string;
  webPartTitle: string;
  isDarkTheme: boolean;
  environmentMessage: string;
  hasTeamsContext: boolean;
  userDisplayName: string;
  browsePageUrl: string;
  typeTermSetId: string;
  programTermSetId: string;
  spHttpClient: SPHttpClient;
  webAbsoluteUrl: string;
}
