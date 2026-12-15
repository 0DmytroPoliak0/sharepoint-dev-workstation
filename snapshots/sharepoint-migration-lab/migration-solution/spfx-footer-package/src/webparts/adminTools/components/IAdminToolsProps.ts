export interface IAdminToolsProps {
  description: string;
  isDarkTheme: boolean;
  environmentMessage: string;
  hasTeamsContext: boolean;
  userDisplayName: string;
  /**
   * Minimal SPFx pageContext needed to initialize PnP/SPFx behaviors.
   * (Used for provisioning and permission checks.)
   */
  spfxPageContext: any;
  /** SharePoint login name of the current user (used for Owners group membership checks). */
  userLoginName: string;
  /** SharePoint web title (used to build group name: "[site name] FH document library contributors"). */
  siteTitle: string;
}
