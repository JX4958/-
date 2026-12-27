// 狮山·银杏主题，提供浅色与深色两套配色。
export interface ThemeColors {
  bg: string;
  surface: string;
  surfaceAlt: string;
  primary: string;
  primarySoft: string;
  textPrimary: string;
  textSecondary: string;
  divider: string;
  tabInactive: string;
  tabBar: string;
  tabBarSheen: string;
  navBar: string;
  navContent: string;
  statusBar: string;
  statusContent: string;
  cardShadow: string;
  barTint: string;
  barLight: string;
}

export class Theme {
  static readonly LIGHT: ThemeColors = {
    bg: '#F4F7F3',
    surface: '#FFFFFF',
    surfaceAlt: '#EEF3ED',
    primary: '#1B7A4B',
    primarySoft: '#E3F1EA',
    textPrimary: '#1F2421',
    textSecondary: '#6B7468',
    divider: '#E7EBE6',
    tabInactive: '#9AA39C',
    tabBar: '#E6EFE9',
    tabBarSheen: 'rgba(255,255,255,0.9)',
    navBar: '#00000000',
    navContent: '#1F2421',
    statusBar: '#00000000',
    statusContent: '#1F2421',
    cardShadow: 'rgba(20,40,28,0.06)',
    barTint: '#00FFFFFF',
    barLight: '#40B7E7CF'
  };

  static readonly DARK: ThemeColors = {
    bg: '#0E1411',
    surface: '#1A221E',
    surfaceAlt: '#22302A',
    primary: '#4FB37F',
    primarySoft: '#1E3A2C',
    textPrimary: '#E8EFE9',
    textSecondary: '#9AA89E',
    divider: '#2A322C',
    tabInactive: '#74807A',
    tabBar: '#16201B',
    tabBarSheen: 'rgba(255,255,255,0.10)',
    navBar: '#00000000',
    navContent: '#E8EFE9',
    statusBar: '#00000000',
    statusContent: '#E8EFE9',
    cardShadow: 'rgba(0,0,0,0.4)',
    barTint: '#14000000',
    barLight: '#40CFE4DA'
  };

  static of(isDark: boolean): ThemeColors {
    return isDark ? Theme.DARK : Theme.LIGHT;
  }
}
