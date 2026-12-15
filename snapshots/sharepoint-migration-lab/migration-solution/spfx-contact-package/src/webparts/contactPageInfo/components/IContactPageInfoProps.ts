import { SPHttpClient } from '@microsoft/sp-http';

export interface IContactPageInfoProps {
  description: string;
  isDarkTheme: boolean;
  environmentMessage: string;
  hasTeamsContext: boolean;
  userDisplayName: string;
  spHttpClient: SPHttpClient;
  webAbsoluteUrl: string;
  listId?: string;
  listItemId?: number;
}
