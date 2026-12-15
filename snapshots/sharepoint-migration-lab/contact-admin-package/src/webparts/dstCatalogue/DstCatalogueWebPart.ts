import * as React from 'react';
import * as ReactDom from 'react-dom';
import { Version } from '@microsoft/sp-core-library';
import {
  type IPropertyPaneConfiguration,
  PropertyPaneTextField
} from '@microsoft/sp-property-pane';
import { BaseClientSideWebPart } from '@microsoft/sp-webpart-base';
import { IReadonlyTheme } from '@microsoft/sp-component-base';

import * as strings from 'DstCatalogueWebPartStrings';
import DstCatalogue from './components/DstCatalogue';
import { IDstCatalogueProps } from './components/IDstCatalogueProps';

export interface IDstCatalogueWebPartProps {
  description: string;
  title: string;
  browsePageUrl: string;
  typeTermSetId: string;
  programTermSetId: string;
}

export default class DstCatalogueWebPart extends BaseClientSideWebPart<IDstCatalogueWebPartProps> {

  private _isDarkTheme: boolean = false;
  private _environmentMessage: string = '';

  public render(): void {
    const element: React.ReactElement<IDstCatalogueProps> = React.createElement(
      DstCatalogue,
      {
        description: this.properties.description,
        webPartTitle: this.properties.title || 'DST Catalogue',
        isDarkTheme: this._isDarkTheme,
        environmentMessage: this._environmentMessage,
        hasTeamsContext: !!this.context.sdks.microsoftTeams,
        userDisplayName: this.context.pageContext.user.displayName,
        browsePageUrl: this.properties.browsePageUrl || '',
        typeTermSetId: this.properties.typeTermSetId || '',
        programTermSetId: this.properties.programTermSetId || '',
        spHttpClient: this.context.spHttpClient,
        webAbsoluteUrl: this.context.pageContext.web.absoluteUrl
      }
    );

    ReactDom.render(element, this.domElement);
  }

  protected onInit(): Promise<void> {
    return this._getEnvironmentMessage().then(message => {
      this._environmentMessage = message;
    });
  }



  private _getEnvironmentMessage(): Promise<string> {
    if (!!this.context.sdks.microsoftTeams) { // running in Teams, office.com or Outlook
      return this.context.sdks.microsoftTeams.teamsJs.app.getContext()
        .then(context => {
          let environmentMessage: string = '';
          switch (context.app.host.name) {
            case 'Office': // running in Office
              environmentMessage = this.context.isServedFromLocalhost ? strings.AppLocalEnvironmentOffice : strings.AppOfficeEnvironment;
              break;
            case 'Outlook': // running in Outlook
              environmentMessage = this.context.isServedFromLocalhost ? strings.AppLocalEnvironmentOutlook : strings.AppOutlookEnvironment;
              break;
            case 'Teams': // running in Teams
            case 'TeamsModern':
              environmentMessage = this.context.isServedFromLocalhost ? strings.AppLocalEnvironmentTeams : strings.AppTeamsTabEnvironment;
              break;
            default:
              environmentMessage = strings.UnknownEnvironment;
          }

          return environmentMessage;
        });
    }

    return Promise.resolve(this.context.isServedFromLocalhost ? strings.AppLocalEnvironmentSharePoint : strings.AppSharePointEnvironment);
  }

  protected onThemeChanged(currentTheme: IReadonlyTheme | undefined): void {
    if (!currentTheme) {
      return;
    }

    this._isDarkTheme = !!currentTheme.isInverted;
    const {
      semanticColors
    } = currentTheme;

    if (semanticColors) {
      this.domElement.style.setProperty('--bodyText', semanticColors.bodyText || null);
      this.domElement.style.setProperty('--link', semanticColors.link || null);
      this.domElement.style.setProperty('--linkHovered', semanticColors.linkHovered || null);
    }

  }

  protected onDispose(): void {
    ReactDom.unmountComponentAtNode(this.domElement);
  }

  protected get dataVersion(): Version {
    return Version.parse('1.0');
  }

  protected getPropertyPaneConfiguration(): IPropertyPaneConfiguration {
    return {
      pages: [
        {
          header: {
            description: strings.PropertyPaneDescription
          },
          groups: [
            {
              groupName: strings.BasicGroupName,
              groupFields: [
                PropertyPaneTextField('description', {
                  label: strings.DescriptionFieldLabel
                }),
                PropertyPaneTextField('title', {
                  label: strings.WebPartTitleLabel,
                  value: this.properties.title,
                  placeholder: 'DST Catalogue'
                }),
                PropertyPaneTextField('browsePageUrl', {
                  label: strings.BrowsePageUrlLabel,
                  value: this.properties.browsePageUrl,
                  placeholder: 'https://pulse/clinical/dst/Pages/browse.aspx'
                }),
                PropertyPaneTextField('typeTermSetId', {
                  label: strings.TypeTermSetIdLabel,
                  value: this.properties.typeTermSetId,
                  placeholder: strings.TypeTermSetIdPlaceholder
                }),
                PropertyPaneTextField('programTermSetId', {
                  label: strings.ProgramTermSetIdLabel,
                  value: this.properties.programTermSetId,
                  placeholder: strings.ProgramTermSetIdPlaceholder
                })
              ]
            }
          ]
        }
      ]
    };
  }
}
