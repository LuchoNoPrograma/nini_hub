class ProfileProvider {
  const ProfileProvider({
    required this.toolKey,
    required this.displayName,
    required this.productName,
    required this.multiCliTool,
    required this.commandPrefix,
    required this.defaultHomeName,
    required this.executable,
    required this.iconAssetPath,
    required this.credentialFiles,
    required this.supportsUsage,
    required this.supportsDeviceAuth,
    required this.showsDefaultProfile,
    this.supportsAuthMethodChoice = false,
    this.supportsResetCredits = false,
    this.primaryLimitId,
    this.launchArguments = const [],
    this.usageRefreshInterval,
    this.heartbeatModel,
  });

  final String toolKey;
  final String displayName;
  final String productName;
  final String multiCliTool;
  final String commandPrefix;
  final String defaultHomeName;
  final String executable;
  final String iconAssetPath;
  final List<String> credentialFiles;
  final bool supportsUsage;
  final bool supportsDeviceAuth;
  final bool showsDefaultProfile;

  /// Whether linking lets the user pick between browser and device code.
  final bool supportsAuthMethodChoice;

  /// Whether usage reports purchasable quota resets (a Codex-only concept).
  final bool supportsResetCredits;

  /// Primary/global quota limit ID when exhausting that limit blocks the whole
  /// account (`codex`, `claude`, `antigravity`). Null when limit groups are
  /// independent peer pools.
  final String? primaryLimitId;
  final List<String> launchArguments;

  /// How long a quota read stays current before the automatic refresh reads
  /// it again. Null refreshes only when a quota window resets.
  final Duration? usageRefreshInterval;
  final String? heartbeatModel;

  String profileSpec(String name) => '$multiCliTool/$name';

  String commandName(String name) => '$commandPrefix$name';

  bool showsProfileSource(String source) =>
      source != 'default' || showsDefaultProfile;
}

const supportedProfileProviders = <ProfileProvider>[
  ProfileProvider(
    toolKey: 'codex',
    displayName: 'ChatGPT',
    productName: 'Codex',
    multiCliTool: 'codex',
    commandPrefix: 'codex-',
    defaultHomeName: '.codex',
    executable: 'codex',
    iconAssetPath: 'assets/branding/chatgpt-official.png',
    credentialFiles: ['auth.json'],
    supportsUsage: true,
    supportsDeviceAuth: true,
    showsDefaultProfile: true,
    supportsAuthMethodChoice: true,
    supportsResetCredits: true,
    primaryLimitId: 'codex',
    heartbeatModel: 'gpt-6-luna',
    usageRefreshInterval: Duration(minutes: 15),
    launchArguments: [
      '-c',
      'tui.terminal_title=[]',
      '--ask-for-approval',
      'never',
    ],
  ),
  ProfileProvider(
    toolKey: 'claude-cli',
    displayName: 'Claude',
    productName: 'Claude Code',
    multiCliTool: 'claude-cli',
    commandPrefix: 'claude-',
    defaultHomeName: '.claude',
    executable: 'claude',
    iconAssetPath: 'assets/branding/claude-official.png',
    credentialFiles: ['.credentials.json'],
    supportsUsage: true,
    supportsDeviceAuth: true,
    showsDefaultProfile: false,
    primaryLimitId: 'claude',
    heartbeatModel: 'haiku',
    launchArguments: ['--permission-mode', 'bypassPermissions'],
    // A light HTTP read: usage between resets would otherwise stay stale.
    usageRefreshInterval: Duration(minutes: 15),
  ),
  ProfileProvider(
    toolKey: 'agy-cli',
    displayName: 'Antigravity',
    productName: 'Antigravity CLI',
    multiCliTool: 'agy-cli',
    commandPrefix: 'agy-',
    defaultHomeName: '.gemini/antigravity-cli',
    executable: 'agy',
    iconAssetPath: 'assets/branding/antigravity-official.png',
    credentialFiles: ['antigravity-oauth-token'],
    supportsUsage: true,
    supportsDeviceAuth: true,
    showsDefaultProfile: false,
    primaryLimitId: 'antigravity',
    heartbeatModel: 'gemini-4-hydrogen-low',
    launchArguments: ['--dangerously-skip-permissions'],
    usageRefreshInterval: Duration(minutes: 15),
  ),
];

ProfileProvider? profileProviderOrNull(String toolKey) {
  for (final provider in supportedProfileProviders) {
    if (provider.toolKey == toolKey) return provider;
  }
  return null;
}

ProfileProvider profileProvider(String toolKey) {
  final provider = profileProviderOrNull(toolKey);
  if (provider == null) {
    throw StateError('Herramienta de perfil no compatible: $toolKey');
  }
  return provider;
}
