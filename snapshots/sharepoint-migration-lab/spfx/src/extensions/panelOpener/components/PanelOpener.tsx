import { Log } from '@microsoft/sp-core-library';
import * as React from 'react';

import styles from './PanelOpener.module.scss';

export interface IPanelOpenerProps {
  text: string;
}

const LOG_SOURCE: string = 'PanelOpener';

export default class PanelOpener extends React.Component<IPanelOpenerProps> {
  public componentDidMount(): void {
    Log.info(LOG_SOURCE, 'React Element: PanelOpener mounted');
  }

  public componentWillUnmount(): void {
    Log.info(LOG_SOURCE, 'React Element: PanelOpener unmounted');
  }

  public render(): React.ReactElement<IPanelOpenerProps> {
    return (
      <div className={styles.panelOpener}>
        { this.props.text }
      </div>
    );
  }
}
