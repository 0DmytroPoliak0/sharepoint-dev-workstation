declare interface IDstCatalogueWebPartStrings {
  PropertyPaneDescription: string;
  BasicGroupName: string;
  DescriptionFieldLabel: string;
  WebPartTitleLabel: string;
  BrowsePageUrlLabel: string;
  TypeTermSetIdLabel: string;
  TypeTermSetIdPlaceholder: string;
  ProgramTermSetIdLabel: string;
  ProgramTermSetIdPlaceholder: string;
  AppLocalEnvironmentSharePoint: string;
  AppLocalEnvironmentTeams: string;
  AppLocalEnvironmentOffice: string;
  AppLocalEnvironmentOutlook: string;
  AppSharePointEnvironment: string;
  AppTeamsTabEnvironment: string;
  AppOfficeEnvironment: string;
  AppOutlookEnvironment: string;
  UnknownEnvironment: string;
}

declare module 'DstCatalogueWebPartStrings' {
  const strings: IDstCatalogueWebPartStrings;
  export = strings;
}
