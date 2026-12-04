import 'twin_language_picker.dart';
import 'app_strings.dart';
import 'twinconnect_wave_indicator.dart';
import 'dart:ui' show ImageFilter, FontFeature;
import 'dart:io' show Platform, HttpClient, InternetAddress, Process, ProcessException, FileSystemException, SocketException, HttpException;
import 'dart:convert' show utf8;
import 'dart:async' show Timer, TimeoutException, unawaited;

import 'package:flutter/services.dart' show PlatformException;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'protocols.dart';
import 'server_inventory.dart';
import 'server_latency.dart';
import 'fast_server_selection.dart';
import 'connection_choice_store.dart';
import 'vitory_server_visibility.dart';
import 'windows_singbox_preflight.dart';
import 'singbox_profile_validator.dart';
import 'shadowtls_chain.dart';
import 'singbox_windows_config.dart';
import 'windows_singbox_tunnel.dart';
import 'windows_xray_proxy.dart';
import 'windows_sudoku_proxy.dart';
import 'sudoku_client_profile.dart';
import 'mieru_client_profile.dart';
import 'windows_mieru_proxy.dart';
import 'trusttunnel_client_profile.dart';
import 'windows_trusttunnel_proxy.dart';
import 'windows_xray_preflight.dart';
import 'xray_inbound_profiles.dart';
import 'xray_inbound_secure_cache.dart';
import 'xray_inbound_latency.dart';
import 'windows_openconnect_tunnel.dart';
import 'windows_openvpn_tunnel.dart';
import 'windows_l2tp_tunnel.dart';
import 'l2tp_profile.dart';
import 'openvpn_profile_validator.dart';
import 'cisco_openconnect_profile.dart';
import 'connection_bootstrap.dart';
import 'tenant_api.dart';
import 'vpn_policy_store.dart';
import 'global_guard_connection_gate.dart';
import 'vpn_policy.dart';
import 'windows_wireguard.dart';
import 'windows_amneziawg.dart';
import 'tenant_models.dart';
import 'brand_theme.dart';
import 'plan_classification.dart';
import 'account_snapshot.dart';
import 'native_vpn_bridge.dart';
import 'ios_wireguard_controller.dart';
import 'macos_wireguard_controller.dart';
import 'macos_hysteria2_controller.dart';
import 'macos_tuic_controller.dart';
import 'macos_anytls_controller.dart';
import 'macos_naive_controller.dart';
import 'macos_shadowtls_controller.dart';
import 'macos_snell_controller.dart';
import 'macos_socks5_controller.dart';
import 'macos_mieru_controller.dart';
import 'country_flag.dart';
import 'ambient_background.dart';
import 'interactive_glass_card.dart';
import 'tunnel_traffic_chart.dart';
import 'vpn_settings.dart';

/// Authenticated application uses the original visual dashboard layout with live data.

class TwinConnectLiveDashboard extends StatefulWidget {
  const TwinConnectLiveDashboard({
    required this.panel,
    required this.username,
    required this.brand,
    this.onBrandRefresh,
    required this.sessionToken,
    required this.catalog,
    required this.servers,
    this.serverRefreshError,
    required this.native,
    required this.onRefresh,
    required this.plan,
    required this.accountStatus,
    required this.account,
    required this.onLogout,
    required this.onRefreshAccount,
    this.accountError,
    this.simulatorPreview = false,
    this.previewPage = 0,
    super.key,
  });
  final PanelDirectoryEntry panel;
  final String username;
  final BrandPreview brand;
  final Future<bool> Function()? onBrandRefresh;
  final String sessionToken;
  final PanelProtocolCatalog? catalog;
  final AppServerInventory? servers;
  final String? serverRefreshError;
  final NativeProtocolReadiness native;
  final VoidCallback onRefresh;
  final AppPlanClassification? plan;
  final String accountStatus;
  final AppAccountSnapshot? account;
  final VoidCallback onLogout;
  final VoidCallback onRefreshAccount;
  final String? accountError;
  /// Used ONLY by the alternate simulator-preview entry point.
  /// Production sign-in never sets this, and no sample credentials are valid.
  final bool simulatorPreview;
  final int previewPage;
  @override
  State<TwinConnectLiveDashboard> createState() => _TwinConnectLiveDashboardState();
}

class _DemoServer {
  const _DemoServer(this.flag, this.country, this.city, this.protocols);
  final String flag;
  final String country;
  final String city;
  final List<String> protocols;
}

class _TwinConnectLiveDashboardState extends State<TwinConnectLiveDashboard> {
  final WindowsWireGuardController _vpn = const WindowsWireGuardController();
  final IosWireGuardController _iosVpn = const IosWireGuardController();
  final MacWireGuardController _macVpn = const MacWireGuardController();
  final MacHysteria2Controller _macHysteria = const MacHysteria2Controller();
  final MacTuicController _macTuic = const MacTuicController();
  final MacAnyTlsController _macAnyTls = const MacAnyTlsController();
  final MacNaiveController _macNaive = const MacNaiveController();
  final MacShadowTlsController _macShadowTls = const MacShadowTlsController();
  final MacSnellController _macSnell = const MacSnellController();
  final MacSocks5Controller _macSocks5 = const MacSocks5Controller();
  final MacMieruController _macMieru = const MacMieruController();
  Timer? _macOsStatusTimer;
  bool _macOsStatusRefreshing = false;
  String _macOsTunnelState = 'not_configured';
  bool get _macOsTunnelPresent => Platform.isMacOS &&
      const {'connecting', 'os_connected_unverified',
        'reasserting', 'disconnecting'}.contains(_macOsTunnelState);
  final WindowsAmneziaWgController _awg = const WindowsAmneziaWgController();
  late final WindowsSingBoxTunnel _modernTunnel = WindowsSingBoxTunnel(
    onUnexpectedExit: () {
      _modernHealthTimer?.cancel();
      _stopModernTrafficMonitoring();
      // Never leave a credential-bearing local Xray proxy running if
      // the Windows TUN that owns system routes exits unexpectedly.
      if (_xrayProxy.isRunning) {
        _xrayProxy.stop().catchError((Object _) {});
      }
      if (_sudokuProxy.isRunning) {
        _sudokuProxy.stop().catchError((Object _) {});
      }
      if (_mieruProxy.isRunning) {
        _mieruProxy.stop().catchError((Object _) {});
      }
      if (_trusttunnelProxy.isRunning) {
        _trusttunnelProxy.stop().catchError((Object _) {});
      }
      if (!mounted) return;
      setState(() {
        _modernUp = false;
        _vpnError = 'SINGBOX_TUNNEL_EXITED';
        _publicIp = null;
      });
    },
  );
  late final WindowsXrayProxy _xrayProxy = WindowsXrayProxy(
    onUnexpectedExit: () {
      _modernHealthTimer?.cancel();
      _stopModernTrafficMonitoring();
      // The TUN must also stop if its upstream SOCKS process disappears.
      _modernTunnel.stop().catchError((Object _) {});
      if (!mounted) return;
      setState(() {
        _modernUp = false;
        _vpnError = 'XRAY_PROCESS_EXITED';
        _publicIp = null;
      });
    },
  );
  late final WindowsTrustTunnelProxy _trusttunnelProxy =
      WindowsTrustTunnelProxy(onUnexpectedExit: () {
    _modernHealthTimer?.cancel();
    _stopModernTrafficMonitoring();
    _modernTunnel.stop().catchError((Object _) {});
    if (!mounted) return;
    setState(() {
      _modernUp = false;
      _vpnError = _trusttunnelProxy.lastUnexpectedExitReason ??
          'TRUSTTUNNEL_CORE_EXITED';
      _publicIp = null;
    });
  });
  late final WindowsMieruProxy _mieruProxy = WindowsMieruProxy(
    onUnexpectedExit: () {
      _modernHealthTimer?.cancel();
      _stopModernTrafficMonitoring();
      _modernTunnel.stop().catchError((Object _) {});
      if (!mounted) return;
      setState(() {
        _modernUp = false;
        _vpnError = _mieruProxy.exitReason;
        _publicIp = null;
      });
    },
  );
  late final WindowsSudokuProxy _sudokuProxy = WindowsSudokuProxy(
    onUnexpectedExit: () {
      _modernHealthTimer?.cancel();
      _stopModernTrafficMonitoring();
      // The full-tunnel adapter must stop when its Sudoku upstream dies.
      _modernTunnel.stop().catchError((Object _) {});
      if (!mounted) return;
      setState(() {
        _modernUp = false;
        _vpnError = _sudokuProxy.lastUnexpectedExitReason ?? 'SUDOKU_CORE_EXITED';
        _publicIp = null;
      });
    },
  );
  final WindowsOpenConnectTunnel _ciscoTunnel = WindowsOpenConnectTunnel();
  final WindowsOpenVpnTunnel _openVpnTunnel = WindowsOpenVpnTunnel();
  final WindowsL2tpTunnel _l2tpTunnel = WindowsL2tpTunnel();
  bool _modernUp = false;
  Timer? _modernHealthTimer;
  Timer? _modernTrafficTimer;
  bool _modernTrafficBusy = false;
  int? _modernRx;
  int? _modernTx;
  int? _tunnelOriginRx;
  int? _tunnelOriginTx;
  bool _modernHealthBusy = false;
  int _modernHealthFailures = 0;
  String? _modernProtocol;
  String? _ciscoTransportMode;
  String? _modernNodeId;
  final VpnPolicyStore _vpnPolicy = const VpnPolicyStore();
  /// Every protocol switch passes this gate BEFORE interrupting an existing
  /// tunnel. The guard remains active when a VPN disconnects; we must never
  /// disarm it just because a transport process is stopped.
  Future<void> _requireVerifiedGuardIfRequested() async {
    final policy = await _vpnPolicy.loadFailClosed(widget.panel.namespace, widget.username);
    if (!policy.killSwitchRequested) return;
    if (!Platform.isWindows) {
      throw const FormatException('GLOBAL_KILL_SWITCH_UNSUPPORTED_PLATFORM');
    }
    final status = await NativeVpnBridge.globalKillSwitchStatus()
        .timeout(const Duration(seconds: 5));
    GlobalGuardConnectionGate.ensureCanConnect(policy, status);
  }

  bool _vpnBusy = false;
  bool _vpnUp = false;
  bool _vpnVerified = false;
  bool _vpnReady = false;
  bool _awgServiceUp = false;
  bool _awgUnmanaged = false;
  bool _vpnUnmanaged = false;
  bool _vpnCleanup = false;
  int _vpnRx = 0;
  int _vpnTx = 0;
  final List<double> _rxHistory = [];
  final List<double> _txHistory = [];
  DateTime? _lastSampleAt;
  int? _lastSampleRx;
  int? _lastSampleTx;
  String? _lastSampleSource;
  double? _rxBytesPerSecond;
  double? _txBytesPerSecond;

  void _clearTrafficSamples() {
    _rxHistory.clear();
    _txHistory.clear();
    _lastSampleAt = null;
    _lastSampleRx = null;
    _lastSampleTx = null;
    _lastSampleSource = null;
    _rxBytesPerSecond = null;
    _txBytesPerSecond = null;
  }

  // Only measured native byte deltas are plotted; a new connection,
  // counter reset or protocol change starts a fresh baseline.
  void _recordTraffic(String source, int rx, int tx) {
    final now = DateTime.now();
    if (_lastSampleSource != source || _lastSampleAt == null ||
        _lastSampleRx == null || _lastSampleTx == null ||
        rx < _lastSampleRx! || tx < _lastSampleTx!) {
      _clearTrafficSamples();
      _lastSampleSource = source;
      _lastSampleAt = now;
      _lastSampleRx = rx;
      _lastSampleTx = tx;
      return;
    }
    final elapsed = now.difference(_lastSampleAt!).inMilliseconds / 1000;
    if (elapsed < .3) return;
    final rxRate = (rx - _lastSampleRx!) / elapsed;
    final txRate = (tx - _lastSampleTx!) / elapsed;
    _lastSampleAt = now;
    _lastSampleRx = rx;
    _lastSampleTx = tx;
    if (!rxRate.isFinite || !txRate.isFinite ||
        rxRate < 0 || txRate < 0) return;
    _rxBytesPerSecond = rxRate;
    _txBytesPerSecond = txRate;
    _rxHistory.add(rxRate);
    _txHistory.add(txRate);
    if (_rxHistory.length > 24) _rxHistory.removeAt(0);
    if (_txHistory.length > 24) _txHistory.removeAt(0);
  }

  String? _vpnError;
  String? _publicIp;
  int? _httpsLatencyMs;
  bool _autoFastest = false;
  bool _fastestConnecting = false;
  bool _networkRefreshing = false;
  int _networkEpoch = 0;
  Timer? _networkTimer;
  // Only a verified tunnel counts as connected. Tick just the duration label,
  // not the whole blurred dashboard, to avoid unnecessary GPU work.
  final ValueNotifier<int> _connectedSeconds = ValueNotifier<int>(0);
  DateTime? _connectedSince;
  Timer? _durationTicker;
  // Retain one session anchor across dashboard widget remounts. The anchor
  // is never used as proof that a VPN is connected; OS/core status owns that.
  static final Map<String, DateTime> _sessionAnchors = {};
  String get _clockKey => '${widget.panel.namespace}:${widget.username}';

  bool get _verifiedConnectionActive => _modernUp || _vpnVerified;
  bool get _transportStillPresent => _vpnUp || _awgServiceUp ||
      _modernTunnel.isRunning || _ciscoTunnel.isRunning ||
      _openVpnTunnel.isRunning || _l2tpTunnel.isRunning;

  void _updateConnectionClock() {
    if (!_verifiedConnectionActive && !_transportStillPresent) {
      // An initial status probe on a remounted widget can briefly report
      // offline. Only clear an anchor if this instance had seen the session.
      if (_connectedSince != null) {
        _connectedSince = null;
        _sessionAnchors.remove(_clockKey);
      }
      if (_connectedSeconds.value != 0) _connectedSeconds.value = 0;
      return;
    }
    // A temporary native handshake/health probe failure is NOT a disconnect.
    // Keep displaying the elapsed session duration while its tunnel exists.
    if (_connectedSince == null && !_verifiedConnectionActive) return;
    if (_connectedSince == null) {
      _connectedSince = _sessionAnchors.putIfAbsent(
          _clockKey, () => DateTime.now());

      // Remember the actual verified protocol, including manual connections.
      // Fast Server must not guess WireGuard just because it is listed first.
      final verifiedProtocol = _modernUp
          ? _modernProtocol
          : _vpnVerified ? 'wireguard' : null;
      if (verifiedProtocol != null) {
        unawaited(_rememberVerifiedProtocol(verifiedProtocol));
      }
    }
    final seconds = DateTime.now().difference(_connectedSince!).inSeconds;
    if (_connectedSeconds.value != seconds) _connectedSeconds.value = seconds;
  }

  Future<void> _rememberVerifiedProtocol(String protocol) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('twinconnect_last_verified_protocol', protocol);
    } catch (_) {
      // Preference failure must not interrupt a working VPN session.
    }
  }

  static String _formatConnectedSeconds(int seconds) {
    final duration = Duration(seconds: seconds);
    final hours = duration.inHours.toString().padLeft(2, '0');
    final minutes = (duration.inMinutes % 60).toString().padLeft(2, '0');
    final remainder = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return '$hours:$minutes:$remainder';
  }

  String? _activeNodeId;

  final Map<String, int?> _nodePings = {};
  final Map<String, DateTime> _nodePingMeasuredAt = {};
  final Map<String, String> _nodePingErrors = {};
  // Group headers are collapsed by default. Keep expansion state per country,
  // not per server, so refreshed inventories never make the list jump around.
  final Set<String> _expandedCountries = {};
  static const Map<String, String> _countryNamesFa = {
    'DE': 'آلمان', 'TR': 'ترکیه', 'US': 'آمریکا', 'FR': 'فرانسه',
    'GB': 'انگلیس', 'UK': 'انگلیس', 'NL': 'هلند', 'FI': 'فنلاند',
    'IR': 'ایران', 'CA': 'کانادا', 'SE': 'سوئد', 'CH': 'سوئیس',
    'AT': 'اتریش', 'IT': 'ایتالیا', 'ES': 'اسپانیا', 'RU': 'روسیه',
    'HK': 'هنگ‌کنگ', 'JP': 'ژاپن', 'AE': 'امارات', 'SG': 'سنگاپور',
  };
  static const Map<String, String> _countryNamesEn = {
    'DE': 'Germany', 'TR': 'Turkey', 'US': 'United States',
    'FR': 'France', 'GB': 'United Kingdom', 'UK': 'United Kingdom',
    'NL': 'Netherlands', 'FI': 'Finland', 'IR': 'Iran',
    'CA': 'Canada', 'SE': 'Sweden', 'CH': 'Switzerland',
    'AT': 'Austria', 'IT': 'Italy', 'ES': 'Spain', 'RU': 'Russia',
    'HK': 'Hong Kong', 'JP': 'Japan', 'AE': 'United Arab Emirates',
    'SG': 'Singapore',
  };
  String _countryLabel(String code) {
    final normalized = CountryFlag.normalizedCode(code);
    return (_persian ? _countryNamesFa : _countryNamesEn)[normalized]
        ?? normalized;
  }
  final Set<String> _pingingNodes = {};
  bool _pingAllBusy = false;
  bool _statusRefreshing = false;
  bool _nativeReadyRefreshing = false;
  DateTime? _lastNativeReadyCheck;
  int? _latencyFor(AppServer node) => _nodePings.containsKey(node.id)
    ? _nodePings[node.id] : node.latencyMs;

  int? get _connectedServerRtt {
    if (_modernUp && _modernProtocol == 'v2ray' &&
        _selectedXrayNodeId != null && _selectedXrayInboundId != null) {
      final value = _xrayInboundRtts[
          '${_selectedXrayNodeId!}:${_selectedXrayInboundId!}'];
      if (value != null) return value;
    }
    if ((!_vpnUp && !_modernUp) || (_modernUp ? _modernNodeId : _activeNodeId) == null) return null;
    final nodes = widget.servers?.servers;
    if (nodes == null) return null;
    for (final node in nodes) {
      if (node.id == (_modernUp ? _modernNodeId : _activeNodeId)) return _latencyFor(node);
    }
    return null;
  }

  bool get _connectedServerPingApproximate {
    if (_modernUp && _modernProtocol == 'v2ray' &&
        _selectedXrayNodeId != null && _selectedXrayInboundId != null &&
        _xrayInboundRtts['${_selectedXrayNodeId!}:${_selectedXrayInboundId!}'] != null) {
      return false;
    }
    final id = _modernUp ? _modernNodeId : _activeNodeId;
    if (id == null || _nodePings[id] != null) return false;
    return widget.servers?.servers.any(
        (node) => node.id == id && node.latencyMs != null) ?? false;
  }

  Future<void> _refreshNativeReadiness() async {
    if (_nativeReadyRefreshing || !Platform.isWindows) return;
    _nativeReadyRefreshing = true;
    try {
      final native = await NativeVpnBridge.protocolReadiness()
          .timeout(const Duration(seconds: 8));
      if (mounted) setState(() => _vpnReady = native.supports('wireguard'));
      _lastNativeReadyCheck = DateTime.now();
    } catch (_) {
      // Readiness failure must not erase an already verified tunnel state.
    } finally {
      _nativeReadyRefreshing = false;
    }
  }

  Future<void> _probeNode(int index) async {
    final nodes = widget.servers?.servers;
    if (!Platform.isWindows || nodes == null || index < 0 ||
        index >= nodes.length) { return; }
    final node = nodes[index];
    if (_pingingNodes.contains(node.id)) { return; }
    if (node.probeIp == null) {
      if (mounted) { setState(() {
        _nodePings[node.id] = null;
        _nodePingMeasuredAt.remove(node.id);
        _nodePingErrors[node.id] = 'NO_PROBE_ADDRESS';
      }); }
      return;
    }
    setState(() => _pingingNodes.add(node.id));
    int? latency;
    String? error;
    try {
      final clock = Stopwatch()..start();
      final windowsRoot = Platform.environment['SystemRoot'];
      if (windowsRoot == null || windowsRoot.isEmpty) {
        error = 'PING_PROGRAM_UNAVAILABLE';
        return;
      }
      final pingExe = '$windowsRoot\\System32\\PING.EXE';
      final result = await Process.run(pingExe,
        ['-n', '1', '-w', '1500', node.probeIp!],
        runInShell: false).timeout(const Duration(seconds: 4));
      clock.stop();
      if (result.exitCode == 0) {
        final output = result.stdout.toString();
        // Prefer the ICMP reply's RTT when Windows emits an English
        // field; localized Windows installations may omit "time=".
        final match = RegExp(r'time\s*[=<]\s*(\d+)\s*ms',
          caseSensitive: false).firstMatch(output);
        latency = match == null ? null : int.tryParse(match.group(1)!);
        if (latency == null && RegExp(r'time\s*<\s*1\s*ms',
          caseSensitive: false).hasMatch(output)) { latency = 1; }
        // A successful single-reply ping is measured by elapsed time
        // when localized output cannot be parsed. This includes process
        // startup overhead and is explicitly marked approximate.
        if (latency == null) {
          latency = clock.elapsedMilliseconds.clamp(1, 60000).toInt();
          error = 'APPROXIMATE_RTT';
        }
      } else {
        error = 'ICMP_TIMEOUT_OR_BLOCKED';
      }
    } catch (_) {
      error = 'PING_FAILED';
    } finally {
      if (mounted) { setState(() {
        _nodePings[node.id] = latency;
        if (latency != null) {
          _nodePingMeasuredAt[node.id] = DateTime.now();
        } else {
          _nodePingMeasuredAt.remove(node.id);
        }
        if (error == null) {
          _nodePingErrors.remove(node.id);
        } else {
          _nodePingErrors[node.id] = error;
        }
        _pingingNodes.remove(node.id);
      }); }
    }
  }
  Future<void> _probeAllNodes() async {
    final nodes = widget.servers?.servers;
    if (nodes == null || _pingAllBusy) return;
    setState(() => _pingAllBusy = true);
    try {
      for (var start = 0; start < nodes.length && mounted; start += 4) {
        final end = start + 4 < nodes.length ? start + 4 : nodes.length;
        await Future.wait([
          for (var i = start; i < end; i++) _probeNode(i),
        ]);
      }
    } finally {
      if (mounted) setState(() => _pingAllBusy = false);
    }
  }


  /// Find a measured server that actually belongs to the selected protocol.
  /// The panel must re-authorize the protocol before supplying any private
  /// profile. Only node IDs are retained transiently; credentials are never
  /// cached, logged or included in UI diagnostics.
  Future<int?> _fastestAuthorizedIndex(String protocolCode) async {
    final definition = VpnProtocols.byCode(protocolCode);
    if (definition == null || definition.code != protocolCode) {
      throw const FormatException('SELECT_PROTOCOL_FOR_FASTEST');
    }
    final locallyAuthorized = widget.catalog?.entries.any((entry) =>
        entry.protocol.code == protocolCode && entry.selected &&
        entry.configRecordPresent) ?? false;
    if (!locallyAuthorized || !_protocolEntitled(protocolCode)) {
      throw const FormatException('PROTOCOL_NOT_INCLUDED_IN_SUBSCRIPTION');
    }
    final username = widget.username;
    final namespace = widget.panel.namespace;
    final sessionToken = widget.sessionToken;
    await _requireVerifiedGuardIfRequested();
    final api = TenantApi.fromBuildConfig();
    // WireGuard has a stronger OS-native entitlement gate than the legacy
    // per-protocol Windows adapters. Preserve it before requesting secrets.
    if (protocolCode == 'wireguard') {
      final checks = await Future.wait<Object>([
        _vpnPolicy.load(namespace, username),
        NativeVpnBridge.probe(),
      ]);
      final capabilities = checks[1] as NativeVpnCapabilities;
      final native = await NativeVpnBridge.protocolReadiness(
          validatedCapabilities: capabilities);
      NativeVpnBridge.requireProtocolSafeToConnect(
          checks[0] as VpnPolicy, capabilities, definition, native);
    }
    final liveCatalog = await api.loadSessionProtocolCatalog(
        panel: widget.panel, sessionToken: sessionToken);
    if (liveCatalog.namespace != namespace ||
        !liveCatalog.entries.any((entry) =>
            entry.protocol.code == protocolCode && entry.selected &&
            entry.configRecordPresent)) {
      throw const FormatException('PROTOCOL_NOT_INCLUDED_IN_SUBSCRIPTION');
    }
    final profiles = await api.loadSessionNativeProfiles(
        panel: widget.panel, sessionToken: sessionToken,
        protocol: definition,
        native: NativeProtocolReadiness(supportedCodes: {protocolCode}));
    if (!mounted || widget.username != username ||
        widget.panel.namespace != namespace ||
        widget.sessionToken != sessionToken) {
      throw const FormatException('APP_SESSION_CHANGED');
    }
    // v2ray includes independently selectable inbounds; only real panel
    // node assignments can qualify. All other families use item.node_id.
    final entitledNodeIds = <String>{
      for (final item in profiles.items)
        if (item['node_id'] != null) item['node_id'].toString(),
      for (final group in profiles.xrayServerGroups)
        if (group.inbounds.isNotEmpty) group.serverId,
    };
    final servers = widget.servers?.servers ?? const <AppServer>[];
    final candidates = <int>[
      for (var i = 0; i < servers.length; i++)
        if (servers[i].nodeOnline &&
            entitledNodeIds.contains(servers[i].id)) i,
    ];
    if (candidates.isEmpty) {
      throw const FormatException('PROTOCOL_SERVER_PROFILE_MISSING');
    }
    // Probe only eligible nodes. Keep UI responsive for large inventories:
    // a 24-node cap is explicit, and previously measured eligible nodes
    // remain candidates. Never measure unrelated protocols' exit nodes.
    final now = DateTime.now();
    bool fresh(String id) => _nodePingMeasuredAt[id] != null &&
        now.difference(_nodePingMeasuredAt[id]!) <
            const Duration(seconds: 90);
    final missing = candidates.where((i) =>
        !fresh(servers[i].id) &&
        servers[i].probeIp != null).take(24).toList();
    for (var start = 0; start < missing.length && mounted; start += 4) {
      final end = start + 4 < missing.length ? start + 4 : missing.length;
      await Future.wait([
        for (var i = start; i < end; i++) _probeNode(missing[i]),
      ]);
    }
    if (!mounted || widget.username != username ||
        widget.panel.namespace != namespace ||
        widget.sessionToken != sessionToken) {
      throw const FormatException('APP_SESSION_CHANGED');
    }
    final sampled = <String, int?>{
      for (final id in entitledNodeIds)
        if (_nodePingMeasuredAt[id] != null &&
            DateTime.now().difference(_nodePingMeasuredAt[id]!) <
                const Duration(seconds: 90))
          id: _nodePings[id],
    };
    final measured = FastServerSelection.choose(
        servers: servers,
        permittedNodeIds: entitledNodeIds,
        measuredRtts: sampled);
    // An ICMP-blocked host may still accept VPN sessions. Only as a last
    // resort use its panel-reported latency estimate, never an unentitled
    // node, and never label that estimate an actual user-device ping.
    return measured ?? FastServerSelection.chooseReportedEstimate(
        servers: servers, permittedNodeIds: entitledNodeIds);
  }

  /// Legacy VPN engines start outside WireGuard's native capability list.
  /// Check their real bundled prerequisites; absence is not readiness.
  Future<bool> _fastEngineReady(
      String code, NativeProtocolReadiness native) async {
    if (!Platform.isWindows) return false;
    if (code == 'wireguard' || code == 'amneziawg') {
      return native.supports(code);
    }
    if (code == 'cisco') return WindowsOpenConnectTunnel.enginePresent();
    if (code == 'openvpn') return WindowsOpenVpnTunnel.enginePresent();
    if (code == 'v2ray') {
      final checks = await Future.wait<bool>([
        WindowsXrayPreflight.enginePresent(),
        WindowsSingBoxPreflight.enginePresent(),
      ]);
      return checks.every((ok) => ok);
    }
    if (code == 'l2tp') return true; // Built-in Windows RAS/IPsec transport.
    if (code == 'sudoku') {
      final checks = await Future.wait<bool>([
        WindowsSudokuProxy.enginePresent(),
        WindowsSingBoxPreflight.enginePresent(),
      ]);
      return checks.every((ok) => ok);
    }
    if (code == 'mieru') {
      final checks = await Future.wait<bool>([
        WindowsMieruProxy.enginePresent(),
        WindowsSingBoxPreflight.enginePresent(),
      ]);
      return checks.every((ok) => ok);
    }
    if (code == 'trusttunnel') {
      final checks = await Future.wait<bool>([
        WindowsTrustTunnelProxy.enginePresent(),
        WindowsSingBoxPreflight.enginePresent(),
      ]);
      return checks.every((ok) => ok);
    }
    if (SingBoxProfileValidator.supportsFamily(code)) {
      return WindowsSingBoxPreflight.enginePresent();
    }
    return false;
  }

  Future<void> _enableFastestAndConnect() async {
    if (_vpnBusy || _fastestConnecting || _verifiedConnectionActive ||
        _vpnUp || _modernUp || _vpnCleanup || !Platform.isWindows) return;
    final authorized = widget.catalog?.entries.where((entry) =>
        entry.selected && entry.configRecordPresent &&
        _protocolEntitled(entry.protocol.code))
        .map((entry) => entry.protocol.code).toSet() ?? <String>{};
    if (authorized.isEmpty) {
      setState(() => _vpnError = 'PROTOCOL_NOT_INCLUDED_IN_SUBSCRIPTION');
      return;
    }
    final previousFilter = _filter;
    final previousSelected = _selected;
    final manualRevision = _choiceRevision;
    setState(() { _fastestConnecting = true; _vpnError = null; });
    try {
      final checks = await Future.wait<Object>([
        NativeVpnBridge.protocolReadiness()
            .timeout(const Duration(seconds: 8)),
        SharedPreferences.getInstance(),
      ]);
      if (!mounted) return;
      final native = checks[0] as NativeProtocolReadiness;
      final prefs = checks[1] as SharedPreferences;
      final preferred = _filter != 'all'
          ? _filter
          : prefs.getString('twinconnect_last_verified_protocol');
      final priority = <String>[
        'hysteria2', 'tuic', 'anytls', 'v2ray', 'openvpn', 'cisco',
        'shadowtls', 'naive', 'snell', 'mieru', 'trusttunnel',
        'amneziawg', 'wireguard', 'l2tp', 'sudoku', 'socks5',
      ];
      final choices = <String>[
        if (preferred != null && authorized.contains(preferred)) preferred,
        if (_filter == 'all')
          for (final code in priority)
            if (code != preferred && authorized.contains(code)) code,
      ];
      String? selectedProtocol;
      int? selectedIndex;
      for (final code in choices) {
        if (!await _fastEngineReady(code, native)) {
          if (_filter != 'all') {
            throw const FormatException('NATIVE_PROTOCOL_ENGINE_NOT_READY');
          }
          continue;
        }
        try {
          final index = await _fastestAuthorizedIndex(code);
          if (index != null) {
            selectedProtocol = code;
            selectedIndex = index;
            break;
          }
          if (_filter != 'all') {
            throw const FormatException('NO_MEASURED_SERVER');
          }
        } on FormatException catch (error) {
          if (_filter != 'all' ||
              !const {'PROTOCOL_SERVER_PROFILE_MISSING',
                      'NO_MEASURED_SERVER'}
                  .contains(error.message)) {
            rethrow;
          }
          // In All mode only, check another authorized/installed family.
        }
      }
      if (!mounted || _choiceRevision != manualRevision) return;
      if (selectedProtocol == null || selectedIndex == null) {
        throw const FormatException('NO_MEASURED_SERVER');
      }
      // The fast chooser already validated profile membership and measured
      // the exact node. Don't run a second global (possibly wrong) choice.
      setState(() {
        _filter = selectedProtocol!;
        _selected = selectedIndex!;
        _autoFastest = false;
        _page = 'home';
      });
      await _toggleVpn();
      if (!mounted || _choiceRevision != manualRevision) return;
      final connected = _verifiedConnectionActive && _vpnError == null;
      setState(() {
        // Fast Server chooses a transport for THIS connection only. The
        // protocol and node selected by the user remain unchanged.
        _autoFastest = connected;
        _filter = previousFilter;
        _selected = previousSelected;
      });
      if (connected) {
        try {
          await prefs.setString(
              'twinconnect_last_verified_protocol', selectedProtocol);
        } catch (_) {
          // The verified tunnel remains connected if preferences are locked.
        }
      }
    } catch (error) {
      if (mounted && _choiceRevision == manualRevision) {
        setState(() {
          _vpnError = _errorText(error);
          _autoFastest = false;
          _filter = previousFilter;
          _selected = previousSelected;
        });
      }
    } finally {
      if (mounted) setState(() => _fastestConnecting = false);
    }
  }

  void _resetNetworkStats() {
    _networkEpoch++;
    _networkTimer?.cancel();
    _networkTimer = null;
    _publicIp = null;
    _httpsLatencyMs = null;
  }

  Future<void> _readNetworkStats() async {
    if (!mounted || !_vpnVerified || _networkRefreshing) return;
    _networkRefreshing = true;
    final epoch = _networkEpoch;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final clock = Stopwatch()..start();
      final request = await client.getUrl(Uri.https('api.ipify.org', '/'));
      final response = await request.close().timeout(const Duration(seconds: 7));
      final ip = (await utf8.decoder.bind(response).join()).trim();
      clock.stop();
      if (response.statusCode != 200 ||
          ip.length > 45 || InternetAddress.tryParse(ip) == null) {
        throw const FormatException('PUBLIC_IP_UNAVAILABLE');
      }
      if (!mounted || epoch != _networkEpoch || !_vpnVerified) return;
      setState(() {
        _publicIp = ip;
        _httpsLatencyMs = clock.elapsedMilliseconds;
      });
    } catch (_) {
      if (mounted && epoch == _networkEpoch && _vpnVerified) {
        setState(() { _publicIp = null; _httpsLatencyMs = null; });
      }
    } finally {
      client.close(force: true);
      _networkRefreshing = false;
    }
  }

  void _startNetworkStats() {
    _networkTimer?.cancel();
    if (!_vpnUp) return;
    if (_vpnVerified) _readNetworkStats();
    _networkTimer = Timer.periodic(const Duration(seconds: 12), (_) {
      if (!mounted) return;
      _refreshVpnStatus();
      if (_vpnVerified) _readNetworkStats();
    });
  }

  Future<void> _disconnectAndSignOut() async {
    if (_vpnBusy) return;
    if (_vpnUnmanaged) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('تونل فعلی توسط TwinConnect مدیریت نمی‌شود.',
          'The current tunnel is not managed by TwinConnect.')),
      ));
      return;
    }
    setState(() { _vpnBusy = true; _vpnError = null; });
    try {
      if (Platform.isMacOS) {
        // macOS must never run the Windows service adapter on sign-out.
        // Do not revoke login while the OS still owns a VPN tunnel.
        var state = (await _macVpn.status())['state'];
        if (const {'connecting', 'os_connected_unverified', 'reasserting',
              'disconnecting'}.contains(state)) {
          await _macVpn.stop();
          var stopped = false;
          for (var attempt = 0; attempt < 8; attempt++) {
            await Future<void>.delayed(const Duration(milliseconds: 500));
            state = (await _macVpn.status())['state'];
            if (const {'disconnected', 'not_configured', 'invalid'}
                .contains(state)) {
              stopped = true;
              break;
            }
          }
          if (!stopped) {
            throw const FormatException('MACOS_TUNNEL_NOT_STOPPED');
          }
        } else if (!const {'disconnected', 'not_configured', 'invalid'}
            .contains(state)) {
          throw const FormatException('MACOS_TUNNEL_STATUS_UNKNOWN');
        }
        if (!mounted) return;
        setState(() {
          _macOsTunnelState = 'disconnected';
          _vpnUp = false;
          _vpnVerified = false;
          _activeNodeId = null;
        });
        widget.onLogout();
        return;
      }
      if (_modernTunnel.isRunning || _xrayProxy.isRunning || _sudokuProxy.isRunning || _mieruProxy.isRunning || _trusttunnelProxy.isRunning ||
          _ciscoTunnel.isRunning ||
          _openVpnTunnel.hasChild || _l2tpTunnel.hasChild || _modernUp) {
        _modernHealthTimer?.cancel();
        _stopModernTrafficMonitoring();
        if (_ciscoTunnel.isRunning) {
          await _ciscoTunnel.stop();
        } else if (_openVpnTunnel.hasChild) {
          await _openVpnTunnel.stop();
        } else if (_l2tpTunnel.hasChild) {
          await _l2tpTunnel.stop();
        } else if (_modernTunnel.isRunning) {
          await _modernTunnel.stop();
        }
        if (_xrayProxy.isRunning) await _xrayProxy.stop();
      if (_sudokuProxy.isRunning) await _sudokuProxy.stop();
      if (_mieruProxy.isRunning) await _mieruProxy.stop();
      if (_trusttunnelProxy.isRunning) await _trusttunnelProxy.stop();
      if (_awgServiceUp) {
        await _awg.stop();
        _awgServiceUp = false;
      }
        if (!mounted) return;
        setState(() { _modernUp = false; _modernProtocol = null; _modernNodeId = null; });
      }
      // Do not clear the stored login while a managed VPN is still active.
      // Always read the native state, even if the UI appears disconnected.
      var status = await _vpn.status().timeout(const Duration(seconds: 10));
      if (status['state'] == 'unmanaged_service') {
        throw const FormatException('UNMANAGED_WIREGUARD_SERVICE');
      }
      if (status['state'] != 'down') {
        await _vpn.stop().timeout(const Duration(seconds: 20));
        status = await _vpn.status().timeout(const Duration(seconds: 10));
      }
      if (status['state'] != 'down') {
        throw const FormatException('TUNNEL_NOT_STOPPED');
      }
      if (!mounted) return;
      _resetNetworkStats();
      setState(() {
        _vpnUp = false;
        _vpnVerified = false;
        _vpnCleanup = false;
        _activeNodeId = null;
        _vpnRx = 0;
        _vpnTx = 0;
      });
      widget.onLogout();
    } catch (error) {
      if (!mounted) return;
      setState(() => _vpnError = _errorText(error));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr(
          'قطع امن تونل انجام نشد؛ حساب همچنان وارد است.',
          'Could not safely disconnect; account remains signed in.',
        )),
      ));
    } finally {
      if (mounted) setState(() => _vpnBusy = false);
    }
  }

  // Check the active route periodically without restarting a functioning
  // tunnel. Two consecutive failures flag degraded routing, but do not
  // override a user's selection or unexpectedly disconnect them.
  void _stopModernTrafficMonitoring() {
    _modernTrafficTimer?.cancel();
    _modernTrafficTimer = null;
    _modernRx = null;
    _modernTx = null;
    _tunnelOriginRx = null;
    _tunnelOriginTx = null;
    _clearTrafficSamples();
  }

  Future<void> _refreshModernTraffic() async {
    if (!mounted || !_modernUp || _modernTrafficBusy) return;
    _modernTrafficBusy = true;
    try {
      final activeProtocol = _modernProtocol;
      final isCisco = activeProtocol == 'cisco';
      final isOpenVpn = activeProtocol == 'openvpn';
      final isL2tp = activeProtocol == 'l2tp';
      final totals = isCisco
          ? await _ciscoTunnel.readTrafficTotals()
          : isOpenVpn
              ? await _openVpnTunnel.readTrafficTotals()
              : isL2tp
                  ? await _l2tpTunnel.readTrafficTotals()
                  : await _modernTunnel.readTrafficTotals();
      if (!mounted || !_modernUp || totals == null ||
          activeProtocol != _modernProtocol) return;
      int rx = totals.received;
      int tx = totals.sent;
      if (isCisco || isOpenVpn || isL2tp) {
        _tunnelOriginRx ??= rx;
        _tunnelOriginTx ??= tx;
        // Show bytes transferred during this connection, not lifetime totals.
        rx = rx >= _tunnelOriginRx! ? rx - _tunnelOriginRx! : 0;
        tx = tx >= _tunnelOriginTx! ? tx - _tunnelOriginTx! : 0;
      }
      // A zero-traffic interval must report 0 B/s, not leave the last
      // nonzero speed on screen. Reuse the existing 2-second counter poll:
      // no downloads, speed tests, or per-server background probes.
      setState(() {
        _modernRx = rx;
        _modernTx = tx;
        _recordTraffic('modern:$activeProtocol', rx, tx);
      });
    } finally {
      _modernTrafficBusy = false;
    }
  }

  void _startModernTrafficMonitoring() {
    _stopModernTrafficMonitoring();
    if (!_modernUp) return;
    _refreshModernTraffic();
    _modernTrafficTimer = Timer.periodic(
      const Duration(seconds: 2), (_) => _refreshModernTraffic(),
    );
  }

  void _startModernHealthMonitoring() {
    _modernHealthTimer?.cancel();
    _modernHealthFailures = 0;
    _modernHealthTimer = Timer.periodic(const Duration(seconds: 25), (_) async {
      if (!mounted || !_modernUp || _vpnBusy || _modernHealthBusy) return;
      _modernHealthBusy = true;
      try {
        final healthy = ((_modernProtocol == 'v2ray' &&
              !_xrayProxy.isRunning) ||
              (_modernProtocol == 'sudoku' && !_sudokuProxy.isRunning))
            ? false
            : _modernProtocol == 'cisco'
            ? await _ciscoTunnel.checkHealth()
            : _modernProtocol == 'openvpn'
                ? await _openVpnTunnel.checkHealth()
                : _modernProtocol == 'l2tp'
                    ? await _l2tpTunnel.checkHealth()
                    : await _modernTunnel.checkHealth();
        if (!mounted || !_modernUp || _vpnBusy) return;
        // Losing the Cisco child or its verified egress must never leave
        // an "online" badge visible for an unverified tunnel.
        if (!healthy && _modernProtocol == 'l2tp') {
          _modernHealthFailures++;
          if (!_l2tpTunnel.isRunning || _modernHealthFailures >= 2) {
            _modernHealthTimer?.cancel();
            setState(() {
              _modernUp = false;
              _publicIp = null;
              _vpnError = _l2tpTunnel.lastHealthError ??
                  (_l2tpTunnel.hasChild
                    ? 'L2TP_HEALTH_DEGRADED' : 'L2TP_CONNECTION_FAILED');
            });
          }
          return;
        }
        if (!healthy && _modernProtocol == 'openvpn') {
          _modernHealthFailures++;
          if (!_openVpnTunnel.isRunning || _modernHealthFailures >= 2) {
            _modernHealthTimer?.cancel();
            setState(() {
              _modernUp = false;
              _publicIp = null;
              _vpnError = _openVpnTunnel.isRunning
                  ? 'OPENVPN_HEALTH_DEGRADED' : 'OPENVPN_PROCESS_EXITED';
            });
          }
          return; // OpenVPN must not fall through to sing-box diagnostics.
        }
        if (!healthy && _modernProtocol == 'cisco') {
          _modernHealthFailures++;
          if (!_ciscoTunnel.isRunning || _modernHealthFailures >= 2) {
            _modernHealthTimer?.cancel();
            setState(() {
              _modernUp = false;
              _publicIp = null;
              _vpnError = _ciscoTunnel.lastHealthError ??
                  (_ciscoTunnel.isRunning
                    ? 'CISCO_HEALTH_DEGRADED' : 'CISCO_PROCESS_EXITED');
            });
          }
          // Cisco has its own health state. Never increment the generic
          // sing-box failure counter again in the same polling cycle.
          return;
        }
        if (healthy && _modernProtocol == 'cisco') {
          _modernHealthFailures = 0;
          final mode = await _ciscoTunnel.transportMode();
          if (!mounted || !_modernUp || _modernProtocol != 'cisco') return;
          final liveExitIp = _ciscoTunnel.exitIp;
          if (_ciscoTransportMode != mode ||
              (liveExitIp != null && _publicIp != liveExitIp)) {
            setState(() {
              _ciscoTransportMode = mode;
              // Display only a re-verified non-baseline exit IP.
              if (liveExitIp != null) _publicIp = liveExitIp;
            });
          }
          // A third-party public-IP service may time out while the native
          // OpenConnect child stays alive. Warn, but do not fake a disconnect.
          final reason = _ciscoTunnel.lastHealthError;
          if (reason != null && _vpnError != reason) {
            setState(() => _vpnError = reason);
          } else if (reason == null &&
              _vpnError == 'CISCO_EGRESS_RECHECK_UNAVAILABLE') {
            setState(() => _vpnError = null);
          }
          return;
        }
        if (healthy) {
          _modernHealthFailures = 0;
          if (_vpnError == 'SINGBOX_TUN_HEALTH_DEGRADED') {
            setState(() => _vpnError = null);
          }
        } else {
          _modernHealthFailures++;
          if (_modernHealthFailures >= 2 &&
              _vpnError != 'SINGBOX_TUN_HEALTH_DEGRADED') {
            setState(() => _vpnError = 'SINGBOX_TUN_HEALTH_DEGRADED');
          }
        }
      } finally {
        _modernHealthBusy = false;
      }
    });
  }

  // Only a fresh connection with NO existing Windows VPN can overlap the
  // DIRECT pre-TUN IP snapshot with authorized profile delivery. During a
  // protocol switch the baseline MUST be sampled after old routes are gone.
  bool get _canPrefetchDirectBaseline =>
      !_vpnUp && !_vpnCleanup && !_vpnUnmanaged && !_modernUp &&
      !_modernTunnel.isRunning && !_xrayProxy.isRunning && !_sudokuProxy.isRunning &&
      !_ciscoTunnel.isRunning && !_openVpnTunnel.hasChild &&
      !_l2tpTunnel.hasChild;

  Future<({ClientProtocolProfiles profiles, String? baselineIp})>
      _loadNativeProfilesWithBaseline({
    required VpnProtocolDefinition definition,
    required Future<String> Function() directIp,
  }) async {
    final api = TenantApi.fromBuildConfig();
    Future<ClientProtocolProfiles> load() => api.loadSessionNativeProfiles(
      panel: widget.panel, sessionToken: widget.sessionToken,
      protocol: definition,
      native: NativeProtocolReadiness(
        supportedCodes: {definition.code},
      ),
    );
    if (!_canPrefetchDirectBaseline) {
      return (profiles: await load(), baselineIp: null);
    }
    // The sample records its OWN completion time; a slow panel response
    // cannot cause an old baseline to be reused after 8 seconds.
    final both = await Future.wait<Object>([
      load(),
      directIp().then((ip) => (ip: ip, measuredAt: DateTime.now())),
    ]);
    final sample = both[1] as ({String ip, DateTime measuredAt});
    final fresh = DateTime.now().difference(sample.measuredAt) <
        const Duration(seconds: 8);
    return (profiles: both[0] as ClientProtocolProfiles,
            baselineIp: fresh ? sample.ip : null);
  }

  Future<void> _refreshCiscoTransportAfterDelay() async {
    // DTLS starts after TLS authentication. This is diagnostic only and
    // never overrides the native connected/egress verification state.
    await Future<void>.delayed(const Duration(seconds: 6));
    if (!mounted || !_modernUp || _modernProtocol != 'cisco') return;
    final mode = await _ciscoTunnel.transportMode();
    if (mounted && _modernUp && _modernProtocol == 'cisco' &&
        _ciscoTransportMode != mode) {
      setState(() => _ciscoTransportMode = mode);
    }
  }

  Future<void> _startCiscoTunnel(String serverId) async {
    if (_vpnBusy) return;
    setState(() { _vpnBusy = true; _vpnError = null; });
    try {
      await _requireVerifiedGuardIfRequested();
      if (_vpnUnmanaged) {
        throw const FormatException('UNMANAGED_WIREGUARD_SERVICE');
      }
      final authorized = widget.catalog?.entries.any((entry) =>
          entry.protocol.code == 'cisco' && entry.selected &&
          entry.configRecordPresent) ?? false;
      if (!authorized) {
        throw const FormatException('PROTOCOL_NOT_INCLUDED_IN_SUBSCRIPTION');
      }
      if (!await WindowsOpenConnectTunnel.enginePresent()) {
        throw const FormatException('CISCO_ENGINE_UNAVAILABLE');
      }
      final definition = VpnProtocols.byCode('cisco')!;
      final prepared = await _loadNativeProfilesWithBaseline(
        definition: definition,
        directIp: WindowsOpenConnectTunnel.directPublicIp,
      );
      final profiles = prepared.profiles;
      final matches = profiles.items.where((item) =>
          item['node_id']?.toString() == serverId).toList(growable: false);
      if (matches.length != 1) {
        throw const FormatException('CISCO_SERVER_PROFILE_MISSING');
      }
      // Validate the replacement credentials before disconnecting any VPN.
      final target = CiscoOpenConnectProfile.fromItem(matches.single);
      if (_vpnUp || _vpnCleanup) {
        await _vpn.stop().timeout(const Duration(seconds: 20));
        final stopped = await _vpn.status().timeout(
            const Duration(seconds: 10));
        if (stopped['state'] != 'down') {
          throw const FormatException('PREVIOUS_TUNNEL_NOT_STOPPED');
        }
        if (!mounted) return;
        setState(() {
          _vpnUp = false;
          _vpnVerified = false;
          _vpnCleanup = false;
          _activeNodeId = null;
          _vpnRx = 0;
          _vpnTx = 0;
          _resetNetworkStats();
        });
      }
      if (_modernTunnel.isRunning || _xrayProxy.isRunning || _sudokuProxy.isRunning ||
          _ciscoTunnel.isRunning ||
          _openVpnTunnel.hasChild || _l2tpTunnel.hasChild) {
        _modernHealthTimer?.cancel();
        _stopModernTrafficMonitoring();
        if (_ciscoTunnel.isRunning) {
          await _ciscoTunnel.stop();
        } else if (_openVpnTunnel.hasChild) {
          await _openVpnTunnel.stop();
        } else if (_l2tpTunnel.hasChild) {
          await _l2tpTunnel.stop();
        } else {
          await _modernTunnel.stop();
        }
        if (_xrayProxy.isRunning) await _xrayProxy.stop();
      if (_sudokuProxy.isRunning) await _sudokuProxy.stop();
      if (_mieruProxy.isRunning) await _mieruProxy.stop();
      if (_trusttunnelProxy.isRunning) await _trusttunnelProxy.stop();
      if (_awgServiceUp) {
        await _awg.stop();
        _awgServiceUp = false;
      }
        if (!mounted) return;
        setState(() {
          _modernUp = false;
          _modernProtocol = null;
          _modernNodeId = null;
          _publicIp = null;
        });
      }
      final verifiedIp = await _ciscoTunnel.start(target,
          baselinePublicIp: prepared.baselineIp);
      if (!mounted) return;
      setState(() {
        _modernUp = true;
        _modernProtocol = 'cisco';
        _ciscoTransportMode = null;
        _modernNodeId = serverId;
        _publicIp = verifiedIp;
        _vpnError = null;
      });
      _startModernTrafficMonitoring();
      _startModernHealthMonitoring();
      unawaited(_refreshCiscoTransportAfterDelay());
    } catch (error) {
      if (mounted) {
        setState(() {
          _modernUp = (_ciscoTunnel.isRunning &&
                  _ciscoTunnel.exitIp != null) || _modernTunnel.isRunning;
          if (!_modernUp) {
            _modernProtocol = null;
            _modernNodeId = null;
            _publicIp = null;
          }
          _vpnError = _errorText(error);
        });
      }
    } finally {
      if (mounted) setState(() => _vpnBusy = false);
    }
  }

  Future<void> _startOpenVpnTunnel(String serverId) async {
    if (_vpnBusy) return;
    setState(() { _vpnBusy = true; _vpnError = null; });
    try {
      await _requireVerifiedGuardIfRequested();
      if (_vpnUnmanaged) {
        throw const FormatException('UNMANAGED_WIREGUARD_SERVICE');
      }
      final authorized = widget.catalog?.entries.any((entry) =>
          entry.protocol.code == 'openvpn' && entry.selected &&
          entry.configRecordPresent) ?? false;
      if (!authorized) {
        throw const FormatException('PROTOCOL_NOT_INCLUDED_IN_SUBSCRIPTION');
      }
      if (!await WindowsOpenVpnTunnel.enginePresent()) {
        throw const FormatException('OPENVPN_ENGINE_NOT_INSTALLED');
      }
      final definition = VpnProtocols.byCode('openvpn')!;
      final prepared = await _loadNativeProfilesWithBaseline(
        definition: definition,
        directIp: WindowsOpenVpnTunnel.publicIp,
      );
      final profiles = prepared.profiles;
      final matches = profiles.items.where((item) =>
          item['node_id']?.toString() == serverId).toList(growable: false);
      if (matches.length != 1) {
        throw const FormatException('OPENVPN_SERVER_PROFILE_MISSING');
      }
      // Validate the replacement credentials before disconnecting any VPN.
      OpenVpnProfileValidator.validate(matches.single);
      final target = matches.single;
      if (_vpnUp || _vpnCleanup) {
        await _vpn.stop().timeout(const Duration(seconds: 20));
        final stopped = await _vpn.status().timeout(
            const Duration(seconds: 10));
        if (stopped['state'] != 'down') {
          throw const FormatException('PREVIOUS_TUNNEL_NOT_STOPPED');
        }
        if (!mounted) return;
        setState(() {
          _vpnUp = false;
          _vpnVerified = false;
          _vpnCleanup = false;
          _activeNodeId = null;
          _vpnRx = 0;
          _vpnTx = 0;
          _resetNetworkStats();
        });
      }
      if (_modernTunnel.isRunning || _xrayProxy.isRunning || _sudokuProxy.isRunning ||
          _ciscoTunnel.isRunning ||
          _openVpnTunnel.hasChild || _l2tpTunnel.hasChild) {
        _modernHealthTimer?.cancel();
        _stopModernTrafficMonitoring();
        if (_ciscoTunnel.isRunning) {
          await _ciscoTunnel.stop();
        } else if (_openVpnTunnel.hasChild) {
          await _openVpnTunnel.stop();
        } else if (_l2tpTunnel.hasChild) {
          await _l2tpTunnel.stop();
        } else {
          await _modernTunnel.stop();
        }
        if (_xrayProxy.isRunning) await _xrayProxy.stop();
      if (_sudokuProxy.isRunning) await _sudokuProxy.stop();
      if (_mieruProxy.isRunning) await _mieruProxy.stop();
      if (_trusttunnelProxy.isRunning) await _trusttunnelProxy.stop();
      if (_awgServiceUp) {
        await _awg.stop();
        _awgServiceUp = false;
      }
        if (!mounted) return;
        setState(() {
          _modernUp = false;
          _modernProtocol = null;
          _modernNodeId = null;
          _publicIp = null;
        });
      }
      final verifiedIp = await _openVpnTunnel.start(target,
          baselinePublicIp: prepared.baselineIp);
      if (!mounted) return;
      setState(() {
        _modernUp = true;
        _modernProtocol = 'openvpn';
        _modernNodeId = serverId;
        _publicIp = verifiedIp;
        _vpnError = null;
      });
      _startModernTrafficMonitoring();
      _startModernHealthMonitoring();
    } catch (error) {
      if (mounted) {
        setState(() {
          _modernUp = (_openVpnTunnel.isRunning &&
                  _openVpnTunnel.exitIp != null) ||
              _ciscoTunnel.isRunning || _modernTunnel.isRunning;
          if (!_modernUp) {
            _modernProtocol = null;
            _modernNodeId = null;
            _publicIp = null;
          }
          _vpnError = _errorText(error);
        });
      }
    } finally {
      if (mounted) setState(() => _vpnBusy = false);
    }
  }

  Future<void> _startL2tpTunnel(String serverId) async {
    if (_vpnBusy) return;
    setState(() { _vpnBusy = true; _vpnError = null; });
    try {
      await _requireVerifiedGuardIfRequested();
      if (_vpnUnmanaged) {
        throw const FormatException('UNMANAGED_WIREGUARD_SERVICE');
      }
      final authorized = widget.catalog?.entries.any((entry) =>
          entry.protocol.code == 'l2tp' && entry.selected &&
          entry.configRecordPresent) ?? false;
      if (!authorized) {
        throw const FormatException('PROTOCOL_NOT_INCLUDED_IN_SUBSCRIPTION');
      }
      final definition = VpnProtocols.byCode('l2tp')!;
      final prepared = await _loadNativeProfilesWithBaseline(
        definition: definition,
        directIp: WindowsL2tpTunnel.directPublicIp,
      );
      final profiles = prepared.profiles;
      final matches = profiles.items.where((item) =>
          item['node_id']?.toString() == serverId).toList(growable: false);
      if (matches.length != 1) {
        throw const FormatException('L2TP_SERVER_PROFILE_MISSING');
      }
      // Validate the replacement credentials before disconnecting any VPN.
      final target = L2tpProfile.fromItem(matches.single);
      if (_vpnUp || _vpnCleanup) {
        await _vpn.stop().timeout(const Duration(seconds: 20));
        final stopped = await _vpn.status().timeout(
            const Duration(seconds: 10));
        if (stopped['state'] != 'down') {
          throw const FormatException('PREVIOUS_TUNNEL_NOT_STOPPED');
        }
        if (!mounted) return;
        setState(() {
          _vpnUp = false;
          _vpnVerified = false;
          _vpnCleanup = false;
          _activeNodeId = null;
          _vpnRx = 0;
          _vpnTx = 0;
          _resetNetworkStats();
        });
      }
      if (_modernTunnel.isRunning || _xrayProxy.isRunning || _sudokuProxy.isRunning ||
          _ciscoTunnel.isRunning ||
          _openVpnTunnel.hasChild || _l2tpTunnel.hasChild) {
        _modernHealthTimer?.cancel();
        _stopModernTrafficMonitoring();
        if (_ciscoTunnel.isRunning) {
          await _ciscoTunnel.stop();
        } else if (_openVpnTunnel.hasChild) {
          await _openVpnTunnel.stop();
        } else if (_l2tpTunnel.hasChild) {
          await _l2tpTunnel.stop();
        } else {
          await _modernTunnel.stop();
        }
        if (_xrayProxy.isRunning) await _xrayProxy.stop();
      if (_sudokuProxy.isRunning) await _sudokuProxy.stop();
      if (_mieruProxy.isRunning) await _mieruProxy.stop();
      if (_trusttunnelProxy.isRunning) await _trusttunnelProxy.stop();
      if (_awgServiceUp) {
        await _awg.stop();
        _awgServiceUp = false;
      }
        if (!mounted) return;
        setState(() {
          _modernUp = false;
          _modernProtocol = null;
          _modernNodeId = null;
          _publicIp = null;
        });
      }
      final verifiedIp = await _l2tpTunnel.start(target,
          baselinePublicIp: prepared.baselineIp);
      if (!mounted) return;
      setState(() {
        _modernUp = true;
        _modernProtocol = 'l2tp';
        _modernNodeId = serverId;
        _publicIp = verifiedIp;
        _vpnError = null;
      });
      _startModernTrafficMonitoring();
      _startModernHealthMonitoring();
    } catch (error) {
      if (mounted) {
        setState(() {
          _modernUp = (_l2tpTunnel.isRunning &&
                  _l2tpTunnel.exitIp != null) ||
              _openVpnTunnel.isRunning ||
              _ciscoTunnel.isRunning || _modernTunnel.isRunning;
          if (!_modernUp) {
            _modernProtocol = null;
            _modernNodeId = null;
            _publicIp = null;
          }
          _vpnError = _errorText(error);
        });
      }
    } finally {
      if (mounted) setState(() => _vpnBusy = false);
    }
  }

  Future<void> _startXrayTunnel(String serverId, {String? inboundId}) async {
    if (_vpnBusy || !Platform.isWindows) return;
    setState(() { _vpnBusy = true; _vpnError = null; });
    try {
      await _requireVerifiedGuardIfRequested();
      if (_vpnUnmanaged || _vpnCleanup) {
        throw const FormatException('PREVIOUS_TUNNEL_NOT_STOPPED');
      }
      final authorized = widget.catalog?.entries.any((entry) =>
          entry.protocol.code == 'v2ray' && entry.selected &&
          entry.configRecordPresent) ?? false;
      if (!authorized) {
        throw const FormatException('PROTOCOL_NOT_INCLUDED_IN_SUBSCRIPTION');
      }
      // Both native binaries are checked independently. Parallel probing
      // removes a redundant serial subprocess wait on cold Windows startup.
      final engines = await Future.wait<bool>([
        WindowsXrayPreflight.enginePresent(),
        WindowsSingBoxPreflight.enginePresent(),
      ]);
      if (!engines[0] || !engines[1]) {
        throw const FormatException('XRAY_OR_TUN_ENGINE_UNAVAILABLE');
      }
      final definition = VpnProtocols.byCode('v2ray')!;
      final response = await TenantApi.fromBuildConfig()
          .loadSessionNativeProfiles(
        panel: widget.panel,
        sessionToken: widget.sessionToken,
        protocol: definition,
        native: const NativeProtocolReadiness(supportedCodes: {'v2ray'}),
      );
      final matches = response.xrayServerGroups
          .where((group) => group.serverId == serverId)
          .expand((group) => group.inbounds)
          .toList(growable: false);
      if (matches.isEmpty) {
        throw const FormatException('XRAY_SERVER_PROFILES_MISSING');
      }
      // Each inbound is a separate server-list choice. Never interrupt the
      // user's connection to show a second selection dialog.
      final requestedInboundId = inboundId ??
          (_explicitNodeId == serverId && _explicitXrayInboundId != null
              ? _explicitXrayInboundId
              : (_selectedXrayNodeId == serverId
                  ? _selectedXrayInboundId : null));
      final eligible = requestedInboundId == null
          ? matches
          : matches.where((item) => item.id == requestedInboundId)
              .toList(growable: false);
      if (eligible.isEmpty) {
        throw const FormatException('XRAY_INBOUND_NOT_AVAILABLE');
      }
      // Legacy Quick Connect (before choosing a specific inbound) uses the
      // first *real* profile from the panel, never a synthetic transport.
      final chosen = eligible.first;
      if (!mounted) return;

      // Prepare and validate the subscription-scoped Xray endpoint BEFORE
      // changing any Windows routes or interrupting an existing tunnel.
      // An existing Xray bridge is stopped only after the replacement was
      // selected; no stale profile or node address is reused.
      if (_modernTunnel.isRunning) await _modernTunnel.stop();
      if (_xrayProxy.isRunning) await _xrayProxy.stop();
      if (_sudokuProxy.isRunning) await _sudokuProxy.stop();
      if (_mieruProxy.isRunning) await _mieruProxy.stop();
      if (_trusttunnelProxy.isRunning) await _trusttunnelProxy.stop();
      if (_awgServiceUp) {
        await _awg.stop();
        _awgServiceUp = false;
      }
      if (_ciscoTunnel.isRunning) await _ciscoTunnel.stop();
      if (_openVpnTunnel.hasChild) await _openVpnTunnel.stop();
      if (_l2tpTunnel.hasChild) await _l2tpTunnel.stop();
      if (_vpnUp || _vpnCleanup) {
        await _vpn.stop().timeout(const Duration(seconds: 20));
        final status = await _vpn.status().timeout(
          const Duration(seconds: 10));
        if (status['state'] != 'down') {
          throw const FormatException('PREVIOUS_TUNNEL_NOT_STOPPED');
        }
        if (mounted) setState(() {
          _vpnUp = false;
          _vpnVerified = false;
          _vpnCleanup = false;
          _activeNodeId = null;
          _vpnRx = 0;
          _vpnTx = 0;
          _resetNetworkStats();
        });
      }
      _modernHealthTimer?.cancel();
      _stopModernTrafficMonitoring();
      if (mounted) setState(() {
        _modernUp = false;
        _modernProtocol = null;
        _modernNodeId = null;
        _publicIp = null;
      });

      // Remote Xray verification and the DIRECT pre-TUN public-IP
      // baseline do not depend on each other. Run both at once rather than
      // adding two separate internet round trips to every connection.
      // Neither result claims VPN connectivity until the TUN is verified.
      final preTunnel = await Future.wait<Object>([
        _xrayProxy.start(chosen),
        WindowsSingBoxTunnel.measureBaselineIp(),
      ]);
      final socksPort = preTunnel[0] as int;
      final baselineIp = preTunnel[1] as String;
      final verifiedExit = _xrayProxy.verifiedExitIp;
      final pinnedEndpointIPv4 = _xrayProxy.pinnedServerIPv4;
      if (verifiedExit == null || pinnedEndpointIPv4 == null) {
        throw const FormatException('XRAY_REMOTE_EGRESS_NOT_VERIFIED');
      }
      // The existing Windows sing-box TUN remains responsible for routing,
      // DNS isolation, and an independent post-route public IP verification.
      final publicIp = await _modernTunnel.start(
        protocol: 'v2ray',
        serverId: serverId,
        profile: const <String, dynamic>{},
        xraySocksPort: socksPort,
        xrayVerifiedExitIp: verifiedExit,
        xrayEndpointIPv4: pinnedEndpointIPv4,
        baselinePublicIp: baselineIp,
      );
      if (!mounted) return;
      setState(() {
        _modernUp = true;
        _modernProtocol = 'v2ray';
        _modernNodeId = serverId;
        _selectedXrayNodeId = serverId;
        _selectedXrayInboundId = chosen.id;
        _publicIp = publicIp;
        _vpnError = null;
      });
      _startModernTrafficMonitoring();
      _startModernHealthMonitoring();
    } catch (error) {
      // Never leave a local Xray upstream alive without its verified TUN.
      if (_xrayProxy.isRunning && !_modernTunnel.isRunning) {
        try { await _xrayProxy.stop(); } catch (_) {}
      }
      if (mounted) setState(() {
        _modernUp = _modernTunnel.isRunning ||
            _ciscoTunnel.isRunning ||
            _openVpnTunnel.isRunning ||
            _l2tpTunnel.isRunning;
        if (!_modernUp) {
          _modernProtocol = null;
          _modernNodeId = null;
          _publicIp = null;
        }
        _vpnError = _errorText(error);
      });
    } finally {
      if (mounted) setState(() => _vpnBusy = false);
    }
  }

  Future<void> _startSudokuTunnel(String serverId) async {
    if (_vpnBusy || !Platform.isWindows) return;
    setState(() { _vpnBusy = true; _vpnError = null; });
    try {
      await _requireVerifiedGuardIfRequested();
      if (_vpnUnmanaged || _vpnCleanup) {
        throw const FormatException('PREVIOUS_TUNNEL_NOT_STOPPED');
      }
      final authorized = widget.catalog?.entries.any((entry) =>
          entry.protocol.code == 'sudoku' && entry.selected &&
          entry.configRecordPresent) ?? false;
      if (!authorized) {
        throw const FormatException('PROTOCOL_NOT_INCLUDED_IN_SUBSCRIPTION');
      }
      final ready = await Future.wait<bool>([
        WindowsSudokuProxy.enginePresent(),
        WindowsSingBoxPreflight.enginePresent(),
      ]);
      if (!ready[0] || !ready[1]) {
        throw const FormatException('SUDOKU_OR_TUN_ENGINE_UNAVAILABLE');
      }
      final profiles = await TenantApi.fromBuildConfig()
          .loadSessionNativeProfiles(
        panel: widget.panel,
        sessionToken: widget.sessionToken,
        protocol: VpnProtocols.byCode('sudoku')!,
        native: const NativeProtocolReadiness(supportedCodes: {'sudoku'}),
      );
      final profile = SudokuClientProfile.resolveDeliveredProfile(
        requestedNodeId: serverId,
        items: profiles.items,
        inventory: widget.servers,
      );
      if (profile == null) {
        throw const FormatException('SUDOKU_SERVER_PROFILE_MISSING');
      }
      // An old displayed Exit can lack a central Sudoku identity while a
      // verified same-country Exit is deliverable. Report the actual node.
      final resolvedServerId = profile.nodeId;
      final fallbackIndex = widget.servers?.servers.indexWhere(
          (server) => server.id == resolvedServerId) ?? -1;
      // Delivery and native engine validation happen BEFORE touching a
      // running VPN. Never leave two active TUN devices or core processes.
      if (_modernTunnel.isRunning) await _modernTunnel.stop();
      if (_xrayProxy.isRunning) await _xrayProxy.stop();
      if (_sudokuProxy.isRunning) await _sudokuProxy.stop();
      if (_mieruProxy.isRunning) await _mieruProxy.stop();
      if (_trusttunnelProxy.isRunning) await _trusttunnelProxy.stop();
      if (_awgServiceUp) {
        await _awg.stop();
        _awgServiceUp = false;
      }
      if (_ciscoTunnel.isRunning) await _ciscoTunnel.stop();
      if (_openVpnTunnel.hasChild) await _openVpnTunnel.stop();
      if (_l2tpTunnel.hasChild) await _l2tpTunnel.stop();
      if (_vpnUp || _vpnCleanup) {
        await _vpn.stop().timeout(const Duration(seconds: 20));
        final status = await _vpn.status()
            .timeout(const Duration(seconds: 10));
        if (status['state'] != 'down') {
          throw const FormatException('PREVIOUS_TUNNEL_NOT_STOPPED');
        }
        if (mounted) setState(() {
          _vpnUp = false;
          _vpnVerified = false;
          _vpnCleanup = false;
          _activeNodeId = null;
          _vpnRx = 0;
          _vpnTx = 0;
          _resetNetworkStats();
        });
      }
      _modernHealthTimer?.cancel();
      _stopModernTrafficMonitoring();
      if (mounted) setState(() {
        _modernUp = false;
        _modernProtocol = null;
        _modernNodeId = null;
        _publicIp = null;
      });

      // The Sudoku core performs its own authenticated Sudoku handshake.
      // In parallel, get a DIRECT pre-TUN public-IP baseline. Both are
      // required before sing-box is allowed to modify Windows routes.
      final preTunnel = await Future.wait<Object>([
        _sudokuProxy.start(profile),
        WindowsSingBoxTunnel.measureBaselineIp().timeout(
          const Duration(seconds: 9),
          onTimeout: () =>
              throw const FormatException('SUDOKU_BASELINE_IP_TIMEOUT'),
        ),
      ]);
      final socksPort = preTunnel[0] as int;
      final baselineIp = preTunnel[1] as String;
      final verifiedExit = _sudokuProxy.verifiedExitIp;
      final endpoint = _sudokuProxy.endpointIpv4;
      if (verifiedExit == null || endpoint == null) {
        throw const FormatException('SUDOKU_REMOTE_EGRESS_UNVERIFIED');
      }
      final ip = await _modernTunnel.start(
        protocol: 'sudoku',
        serverId: resolvedServerId,
        profile: const <String, dynamic>{},
        sudokuSocksPort: socksPort,
        sudokuVerifiedExitIp: verifiedExit,
        sudokuEndpointIPv4: endpoint,
        baselinePublicIp: baselineIp,
      );
      if (!mounted) return;
      setState(() {
        _modernUp = true;
        _modernProtocol = 'sudoku';
        _modernNodeId = resolvedServerId;
        if (fallbackIndex >= 0 && _explicitNodeId == null) {
          _selected = fallbackIndex;
        }
        _publicIp = ip;
        _vpnError = null;
      });
      _startModernTrafficMonitoring();
      _startModernHealthMonitoring();
    } catch (error) {
      if (_sudokuProxy.isRunning && !_modernTunnel.isRunning) {
        try { await _sudokuProxy.stop(); } catch (_) {}
      }
      if (mounted) setState(() {
        _modernUp = _modernTunnel.isRunning ||
            _ciscoTunnel.isRunning ||
            _openVpnTunnel.isRunning ||
            _l2tpTunnel.isRunning;
        if (!_modernUp) {
          _modernProtocol = null;
          _modernNodeId = null;
          _publicIp = null;
        }
        _vpnError = _errorText(error);
      });
    } finally {
      if (mounted) setState(() => _vpnBusy = false);
    }
  }

  /// Dedicated official AmneziaWG native service. Do not pass its
  /// obfuscation settings to plain WireGuard or the sing-box engine.
  Future<void> _startAmneziaWgTunnel(String serverId) async {
    if (_vpnBusy || !Platform.isWindows) return;
    setState(() { _vpnBusy = true; _vpnError = null; });
    try {
      await _requireVerifiedGuardIfRequested();
      if (_vpnUnmanaged || _vpnCleanup || _awgUnmanaged) {
        throw const FormatException('PREVIOUS_TUNNEL_NOT_STOPPED');
      }
      final selected = widget.catalog?.entries.any((entry) =>
          entry.protocol.code == 'amneziawg' && entry.selected &&
          entry.configRecordPresent) ?? false;
      if (!selected) {
        throw const FormatException('PROTOCOL_NOT_INCLUDED_IN_SUBSCRIPTION');
      }
      final api = TenantApi.fromBuildConfig();
      final checked = await Future.wait<Object>([
        api.loadSessionNativeProfiles(
          panel: widget.panel,
          sessionToken: widget.sessionToken,
          protocol: VpnProtocols.byCode('amneziawg')!,
          native: const NativeProtocolReadiness(
              supportedCodes: {'amneziawg'}),
        ),
        _vpnPolicy.load(widget.panel.namespace, widget.username),
      ]);
      final profiles = checked[0] as ClientProtocolProfiles;
      final policy = checked[1] as VpnPolicy;
      // Validate before removing a currently working connection.
      final node = WindowsAmneziaWgController.configForSingleNode(
          profiles, serverId);
      final capability = await _awg.capabilities();
      NativeVpnBridge.requireSafeToConnect(policy, capability);

      if (_modernTunnel.isRunning) await _modernTunnel.stop();
      if (_xrayProxy.isRunning) await _xrayProxy.stop();
      if (_sudokuProxy.isRunning) await _sudokuProxy.stop();
      if (_mieruProxy.isRunning) await _mieruProxy.stop();
      if (_trusttunnelProxy.isRunning) await _trusttunnelProxy.stop();
      if (_awgServiceUp) {
        await _awg.stop();
        _awgServiceUp = false;
      }
      if (_ciscoTunnel.isRunning) await _ciscoTunnel.stop();
      if (_openVpnTunnel.hasChild) await _openVpnTunnel.stop();
      if (_l2tpTunnel.hasChild) await _l2tpTunnel.stop();
      if (_vpnUp || _vpnCleanup) {
        await _vpn.stop().timeout(const Duration(seconds: 20));
        final stopped = await _vpn.status();
        if (stopped['state'] != 'down') {
          throw const FormatException('PREVIOUS_TUNNEL_NOT_STOPPED');
        }
        _vpnUp = false;
        _vpnVerified = false;
        _vpnCleanup = false;
      }
      _modernHealthTimer?.cancel();
      _stopModernTrafficMonitoring();
      final started = await _awg.start(profile: node, policy: policy);
      final up = started['state'] == 'interface_up' ||
          started['state'] == 'peer_verified';
      final verified = started['peerHandshakeVerified'] == true;
      if (!up) throw const FormatException('AWG_NATIVE_TUNNEL_UNAVAILABLE');
      if (!mounted) return;
      setState(() {
        _awgServiceUp = true;
        _modernUp = verified;
        _modernProtocol = 'amneziawg';
        _modernNodeId = serverId;
        _vpnRx = started['rxBytes'] is int ? started['rxBytes'] as int : 0;
        _vpnTx = started['txBytes'] is int ? started['txBytes'] as int : 0;
        _publicIp = null;
        _vpnError = null;
      });
      // Interface-up is not a handshake; poll Windows for a confirmed peer.
      _startNetworkStats();
    } catch (error) {
      if (mounted) setState(() {
        _vpnError = _errorText(error);
      });
    } finally {
      if (mounted) setState(() => _vpnBusy = false);
    }
  }

  Future<void> _startMieruTunnel(String serverId) async {
    if (_vpnBusy || !Platform.isWindows) return;
    setState(() { _vpnBusy = true; _vpnError = null; });
    try {
      await _requireVerifiedGuardIfRequested();
      if (_vpnUnmanaged || _vpnCleanup) {
        throw const FormatException('PREVIOUS_TUNNEL_NOT_STOPPED');
      }
      final authorized = widget.catalog?.entries.any((entry) =>
          entry.protocol.code == 'mieru' && entry.selected &&
          entry.configRecordPresent) ?? false;
      if (!authorized) {
        throw const FormatException('PROTOCOL_NOT_INCLUDED_IN_SUBSCRIPTION');
      }
      final ready = await Future.wait<bool>([
        WindowsMieruProxy.enginePresent(),
        WindowsSingBoxPreflight.enginePresent(),
      ]);
      if (!ready[0] || !ready[1]) {
        throw const FormatException('MIERU_OR_TUN_ENGINE_UNAVAILABLE');
      }
      final profiles = await TenantApi.fromBuildConfig()
          .loadSessionNativeProfiles(
        panel: widget.panel,
        sessionToken: widget.sessionToken,
        protocol: VpnProtocols.byCode('mieru')!,
        native: const NativeProtocolReadiness(supportedCodes: {'mieru'}),
      );
      final matches = profiles.items.where(
        (item) => item['node_id']?.toString() == serverId,
      ).toList(growable: false);
      if (matches.length != 1) {
        throw const FormatException('MIERU_SERVER_PROFILE_MISSING');
      }
      final profile = MieruClientProfile.fromItem(matches.single);
      final resolvedServerId = serverId;
      // Delivery and native engine validation happen BEFORE touching a
      // running VPN. Never leave two active TUN devices or core processes.
      if (_modernTunnel.isRunning) await _modernTunnel.stop();
      if (_xrayProxy.isRunning) await _xrayProxy.stop();
      if (_sudokuProxy.isRunning) await _sudokuProxy.stop();
      if (_mieruProxy.isRunning) await _mieruProxy.stop();
      if (_trusttunnelProxy.isRunning) await _trusttunnelProxy.stop();
      if (_awgServiceUp) {
        await _awg.stop();
        _awgServiceUp = false;
      }
      if (_ciscoTunnel.isRunning) await _ciscoTunnel.stop();
      if (_openVpnTunnel.hasChild) await _openVpnTunnel.stop();
      if (_l2tpTunnel.hasChild) await _l2tpTunnel.stop();
      if (_vpnUp || _vpnCleanup) {
        await _vpn.stop().timeout(const Duration(seconds: 20));
        final status = await _vpn.status()
            .timeout(const Duration(seconds: 10));
        if (status['state'] != 'down') {
          throw const FormatException('PREVIOUS_TUNNEL_NOT_STOPPED');
        }
        if (mounted) setState(() {
          _vpnUp = false;
          _vpnVerified = false;
          _vpnCleanup = false;
          _activeNodeId = null;
          _vpnRx = 0;
          _vpnTx = 0;
          _resetNetworkStats();
        });
      }
      _modernHealthTimer?.cancel();
      _stopModernTrafficMonitoring();
      if (mounted) setState(() {
        _modernUp = false;
        _modernProtocol = null;
        _modernNodeId = null;
        _publicIp = null;
      });

      // The Mieru core performs its own authenticated Mieru handshake.
      // In parallel, get a DIRECT pre-TUN public-IP baseline. Both are
      // required before sing-box is allowed to modify Windows routes.
      final preTunnel = await Future.wait<Object>([
        _mieruProxy.start(profile),
        WindowsSingBoxTunnel.measureBaselineIp().timeout(
          const Duration(seconds: 9),
          onTimeout: () =>
              throw const FormatException('MIERU_BASELINE_IP_TIMEOUT'),
        ),
      ]);
      final socksPort = preTunnel[0] as int;
      final baselineIp = preTunnel[1] as String;
      final verifiedExit = _mieruProxy.verifiedExitIp;
      final endpoint = _mieruProxy.endpointIpv4;
      if (verifiedExit == null || endpoint == null) {
        throw const FormatException('MIERU_REMOTE_EGRESS_UNVERIFIED');
      }
      final ip = await _modernTunnel.start(
        protocol: 'mieru',
        serverId: resolvedServerId,
        profile: const <String, dynamic>{},
        mieruSocksPort: socksPort,
        mieruVerifiedExitIp: verifiedExit,
        mieruEndpointIPv4: endpoint,
        baselinePublicIp: baselineIp,
      );
      if (!mounted) return;
      setState(() {
        _modernUp = true;
        _modernProtocol = 'mieru';
        _modernNodeId = resolvedServerId;
        _publicIp = ip;
        _vpnError = null;
      });
      _startModernTrafficMonitoring();
      _startModernHealthMonitoring();
    } catch (error) {
      if (_mieruProxy.isRunning && !_modernTunnel.isRunning) {
        try { await _mieruProxy.stop(); } catch (_) {}
      }
      if (mounted) setState(() {
        _modernUp = _modernTunnel.isRunning ||
            _ciscoTunnel.isRunning ||
            _openVpnTunnel.isRunning ||
            _l2tpTunnel.isRunning;
        if (!_modernUp) {
          _modernProtocol = null;
          _modernNodeId = null;
          _publicIp = null;
        }
        _vpnError = _errorText(error);
      });
    } finally {
      if (mounted) setState(() => _vpnBusy = false);
    }
  }

  Future<void> _startTrustTunnel(String serverId) async {
    if (_vpnBusy || !Platform.isWindows) return;
    setState(() { _vpnBusy = true; _vpnError = null; });
    try {
      await _requireVerifiedGuardIfRequested();
      if (_vpnUnmanaged || _vpnCleanup) {
        throw const FormatException('PREVIOUS_TUNNEL_NOT_STOPPED');
      }
      final authorized = widget.catalog?.entries.any((entry) =>
          entry.protocol.code == 'trusttunnel' && entry.selected &&
          entry.configRecordPresent) ?? false;
      if (!authorized) {
        throw const FormatException('PROTOCOL_NOT_INCLUDED_IN_SUBSCRIPTION');
      }
      final ready = await Future.wait<bool>([
        WindowsTrustTunnelProxy.enginePresent(),
        WindowsSingBoxPreflight.enginePresent(),
      ]);
      if (!ready[0] || !ready[1]) {
        throw const FormatException('TRUSTTUNNEL_OR_TUN_ENGINE_UNAVAILABLE');
      }
      final profiles = await TenantApi.fromBuildConfig()
          .loadSessionNativeProfiles(
        panel: widget.panel,
        sessionToken: widget.sessionToken,
        protocol: VpnProtocols.byCode('trusttunnel')!,
        native: const NativeProtocolReadiness(supportedCodes: {'trusttunnel'}),
      );
      final matches = profiles.items.where(
        (item) => item['node_id']?.toString() == serverId,
      ).toList(growable: false);
      if (matches.length != 1) {
        throw const FormatException('TRUSTTUNNEL_SERVER_PROFILE_MISSING');
      }
      final profile = TrustTunnelClientProfile.fromItem(matches.single);
      final resolvedServerId = serverId;
      // Delivery and native engine validation happen BEFORE touching a
      // running VPN. Never leave two active TUN devices or core processes.
      if (_modernTunnel.isRunning) await _modernTunnel.stop();
      if (_xrayProxy.isRunning) await _xrayProxy.stop();
      if (_sudokuProxy.isRunning) await _sudokuProxy.stop();
      if (_mieruProxy.isRunning) await _mieruProxy.stop();
      if (_trusttunnelProxy.isRunning) await _trusttunnelProxy.stop();
      if (_awgServiceUp) {
        await _awg.stop();
        _awgServiceUp = false;
      }
      if (_ciscoTunnel.isRunning) await _ciscoTunnel.stop();
      if (_openVpnTunnel.hasChild) await _openVpnTunnel.stop();
      if (_l2tpTunnel.hasChild) await _l2tpTunnel.stop();
      if (_vpnUp || _vpnCleanup) {
        await _vpn.stop().timeout(const Duration(seconds: 20));
        final status = await _vpn.status()
            .timeout(const Duration(seconds: 10));
        if (status['state'] != 'down') {
          throw const FormatException('PREVIOUS_TUNNEL_NOT_STOPPED');
        }
        if (mounted) setState(() {
          _vpnUp = false;
          _vpnVerified = false;
          _vpnCleanup = false;
          _activeNodeId = null;
          _vpnRx = 0;
          _vpnTx = 0;
          _resetNetworkStats();
        });
      }
      _modernHealthTimer?.cancel();
      _stopModernTrafficMonitoring();
      if (mounted) setState(() {
        _modernUp = false;
        _modernProtocol = null;
        _modernNodeId = null;
        _publicIp = null;
      });

      // The TrustTunnel core performs its own authenticated TrustTunnel handshake.
      // In parallel, get a DIRECT pre-TUN public-IP baseline. Both are
      // required before sing-box is allowed to modify Windows routes.
      final preTunnel = await Future.wait<Object>([
        _trusttunnelProxy.start(profile),
        WindowsSingBoxTunnel.measureBaselineIp().timeout(
          const Duration(seconds: 9),
          onTimeout: () =>
              throw const FormatException('TRUSTTUNNEL_BASELINE_IP_TIMEOUT'),
        ),
      ]);
      final socksPort = preTunnel[0] as int;
      final baselineIp = preTunnel[1] as String;
      final verifiedExit = _trusttunnelProxy.verifiedExitIp;
      final endpoint = _trusttunnelProxy.endpointIpv4;
      if (verifiedExit == null || endpoint == null) {
        throw const FormatException('TRUSTTUNNEL_REMOTE_EGRESS_UNVERIFIED');
      }
      final ip = await _modernTunnel.start(
        protocol: 'trusttunnel',
        serverId: resolvedServerId,
        profile: const <String, dynamic>{},
        trusttunnelSocksPort: socksPort,
        trusttunnelVerifiedExitIp: verifiedExit,
        trusttunnelEndpointIPv4: endpoint,
        baselinePublicIp: baselineIp,
      );
      if (!mounted) return;
      setState(() {
        _modernUp = true;
        _modernProtocol = 'trusttunnel';
        _modernNodeId = resolvedServerId;
        _publicIp = ip;
        _vpnError = null;
      });
      _startModernTrafficMonitoring();
      _startModernHealthMonitoring();
    } catch (error) {
      if (_trusttunnelProxy.isRunning && !_modernTunnel.isRunning) {
        try { await _trusttunnelProxy.stop(); } catch (_) {}
      }
      if (mounted) setState(() {
        _modernUp = _modernTunnel.isRunning ||
            _ciscoTunnel.isRunning ||
            _openVpnTunnel.isRunning ||
            _l2tpTunnel.isRunning;
        if (!_modernUp) {
          _modernProtocol = null;
          _modernNodeId = null;
          _publicIp = null;
        }
        _vpnError = _errorText(error);
      });
    } finally {
      if (mounted) setState(() => _vpnBusy = false);
    }
  }

  Future<void> _startModernTunnel(String protocol, String serverId) async {
    if (_vpnBusy) return;
    setState(() { _vpnBusy = true; _vpnError = null; });
    try {
      await _requireVerifiedGuardIfRequested();
      if (_vpnUnmanaged) {
        throw const FormatException('UNMANAGED_WIREGUARD_SERVICE');
      }
      final authorized = widget.catalog?.entries.any((entry) =>
          entry.protocol.code == protocol && entry.selected &&
          entry.configRecordPresent) ?? false;
      if (!authorized) {
        throw const FormatException('PROTOCOL_NOT_INCLUDED_IN_SUBSCRIPTION');
      }
      final definition = VpnProtocols.byCode(protocol);
      if (definition == null ||
          !SingBoxProfileValidator.supportsFamily(protocol)) {
        throw const FormatException('SINGBOX_PROTOCOL_NOT_SUPPORTED');
      }
      if (!await WindowsSingBoxPreflight.enginePresent()) {
        throw const FormatException('SINGBOX_ENGINE_UNAVAILABLE');
      }
      final profiles = await TenantApi.fromBuildConfig().loadSessionNativeProfiles(
        panel: widget.panel,
        sessionToken: widget.sessionToken,
        protocol: definition,
        native: NativeProtocolReadiness(supportedCodes: {protocol}),
      );
      final matches = profiles.items.where((item) =>
          item['node_id']?.toString() == serverId).toList(growable: false);
      if (matches.length != 1) {
        throw const FormatException('MODERN_SERVER_PROFILE_MISSING');
      }
      // ShadowTLS cannot be flattened into one outbound: validate the
      // subscription's two-stage Shadowsocks -> ShadowTLS chain before
      // stopping any existing connection. Other protocols are unchanged.
      if (protocol == 'shadowtls' || protocol == 'snell' ||
          protocol == 'socks5') {
        ShadowTlsChain.fromItem(matches.single);
      }
      // When switching away from a working VPN, validate before stopping
      // it. For a fresh connect the tunnel controller performs the exact
      // same native config validation; avoid starting sing-box twice.
      if (_vpnUp || _vpnCleanup || _modernTunnel.isRunning ||
          _ciscoTunnel.isRunning || _openVpnTunnel.hasChild ||
          _l2tpTunnel.hasChild) {
        final targetConfig = SingBoxWindowsConfig.compose(
            protocol: protocol, item: matches.single);
        if (!await WindowsSingBoxPreflight.checkInMemory(targetConfig)) {
          throw const FormatException('SINGBOX_TUN_CONFIG_INVALID');
        }
      }
      if (_vpnUp || _vpnCleanup) {
        await _vpn.stop().timeout(const Duration(seconds: 20));
        final stopped = await _vpn.status().timeout(
          const Duration(seconds: 10));
        if (stopped['state'] != 'down') {
          throw const FormatException('PREVIOUS_TUNNEL_NOT_STOPPED');
        }
        if (!mounted) return;
        setState(() {
          _vpnUp = false;
          _vpnVerified = false;
          _vpnCleanup = false;
          _activeNodeId = null;
          _vpnRx = 0;
          _vpnTx = 0;
          _resetNetworkStats();
        });
      }
      if (_modernTunnel.isRunning || _xrayProxy.isRunning || _sudokuProxy.isRunning ||
          _ciscoTunnel.isRunning ||
          _openVpnTunnel.hasChild || _l2tpTunnel.hasChild) {
        _modernHealthTimer?.cancel();
        _stopModernTrafficMonitoring();
        if (_ciscoTunnel.isRunning) {
          await _ciscoTunnel.stop();
        } else if (_openVpnTunnel.hasChild) {
          await _openVpnTunnel.stop();
        } else if (_l2tpTunnel.hasChild) {
          await _l2tpTunnel.stop();
        } else {
          await _modernTunnel.stop();
        }
        if (_xrayProxy.isRunning) await _xrayProxy.stop();
      if (_sudokuProxy.isRunning) await _sudokuProxy.stop();
      if (_mieruProxy.isRunning) await _mieruProxy.stop();
      if (_trusttunnelProxy.isRunning) await _trusttunnelProxy.stop();
      if (_awgServiceUp) {
        await _awg.stop();
        _awgServiceUp = false;
      }
        if (!mounted) return;
        setState(() {
          _modernUp = false;
          _publicIp = null;
        });
      }
      final newIp = await _modernTunnel.start(
        protocol: protocol, serverId: serverId, profile: matches.single);
      if (!mounted) return;
      setState(() {
        _modernUp = true;
        _modernProtocol = protocol;
        _modernNodeId = serverId;
        _publicIp = newIp;
        _vpnError = null;
      });
      _startModernTrafficMonitoring();
      _startModernHealthMonitoring();
    } catch (error) {
      if (mounted) {
        setState(() {
          _modernUp = _modernTunnel.isRunning ||
              _ciscoTunnel.isRunning ||
              _openVpnTunnel.isRunning ||
              _l2tpTunnel.isRunning;
          if (!_modernUp) {
            _modernProtocol = null;
            _modernNodeId = null;
          }
          _vpnError = _errorText(error);
        });
      }
    } finally {
      if (mounted) setState(() => _vpnBusy = false);
    }
  }

  Future<void> _stopModernTunnel() async {
    if (_vpnBusy) return;
    _modernHealthTimer?.cancel();
    _stopModernTrafficMonitoring();
    setState(() { _vpnBusy = true; _vpnError = null; });
    try {
      if (_ciscoTunnel.isRunning) {
        await _ciscoTunnel.stop();
      } else if (_openVpnTunnel.hasChild) {
        await _openVpnTunnel.stop();
      } else if (_l2tpTunnel.hasChild) {
        await _l2tpTunnel.stop();
      } else if (_modernTunnel.isRunning) {
        await _modernTunnel.stop();
      }
      if (_xrayProxy.isRunning) await _xrayProxy.stop();
      if (_sudokuProxy.isRunning) await _sudokuProxy.stop();
      if (_mieruProxy.isRunning) await _mieruProxy.stop();
      if (_trusttunnelProxy.isRunning) await _trusttunnelProxy.stop();
      if (_awgServiceUp) {
        await _awg.stop();
        _awgServiceUp = false;
      }
      if (!mounted) return;
      setState(() {
        _modernUp = false;
        _modernProtocol = null;
        _modernNodeId = null;
        _publicIp = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          if (_modernProtocol == 'cisco' && !_ciscoTunnel.isRunning) {
            _modernUp = false;
            _publicIp = null;
            _modernNodeId = null;
            _modernProtocol = null;
          }
          _vpnError = _errorText(error);
        });
      }
    } finally {
      if (mounted) setState(() => _vpnBusy = false);
    }
  }

  Future<void> _selectServerAndConnect(int index) async {
    final nodes = widget.servers?.servers;
    if (nodes == null || index < 0 || index >= nodes.length) {
      if (mounted) setState(() => _vpnError = 'SERVER_NOT_AVAILABLE');
      return;
    }
    // Selection is a UI operation, never dependent on a protocol engine,
    // subscription profile, or an in-flight transport diagnostic.
    final busy = _vpnBusy;
    setState(() {
      _selected = index;
      _explicitNodeId = nodes[index].id;
      // A server tap must not silently change the chosen protocol.
      _page = 'home';
      _autoFastest = false;
      if (!busy) _vpnError = null;
    });
    _persistManualConnectionChoice();
    if (busy) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(tr('سرور انتخاب شد؛ عملیات قبلی هنوز در حال اجراست.',
            'Server selected; previous connection operation is still running.'))));
      return;
    }
    if (!Platform.isWindows) {
      // Selecting a server must never launch a Windows-only VPN process or
      // display a misleading Windows engine error on Android/iPhone.
      // The platform-specific Connect control remains independently gated
      // until a verified native VPN tunnel engine is installed.
      return;
    }
    if (_filter != 'all' && !_protocolEntitled(_filter)) {
      if (mounted) {
        setState(() => _vpnError = 'PROTOCOL_NOT_INCLUDED_IN_SUBSCRIPTION');
      }
      return;
    }
    if (_filter == 'all' && !_protocolEntitled('wireguard')) {
      // Browse all authorized servers without launching unrelated WireGuard.
      return;
    }
    if (_filter != 'all' && _filter != 'wireguard') {
      // Selecting a node when disconnected only changes the selection.
      // While a modern tunnel is connected, switching nodes triggers
      // a verified handoff, after validating the replacement profile.
      if (_modernUp &&
          (_modernNodeId != nodes[index].id || _modernProtocol != _filter)) {
        if (_filter == 'cisco') {
          await _startCiscoTunnel(nodes[index].id);
        } else if (_filter == 'openvpn') {
          await _startOpenVpnTunnel(nodes[index].id);
        } else if (_filter == 'l2tp') {
          await _startL2tpTunnel(nodes[index].id);
        } else if (_filter == 'v2ray') {
          await _startXrayTunnel(nodes[index].id);
        } else if (_filter == 'sudoku') {
          await _startSudokuTunnel(nodes[index].id);
        } else if (_filter == 'mieru') {
          await _startMieruTunnel(nodes[index].id);
        } else if (_filter == 'trusttunnel') {
          await _startTrustTunnel(nodes[index].id);
        } else if (_filter == 'amneziawg') {
          await _startAmneziaWgTunnel(nodes[index].id);
        } else if (SingBoxProfileValidator.supportsFamily(_filter)) {
          await _startModernTunnel(_filter, nodes[index].id);
        }

      }
      return;
    }
    final targetId = nodes[index].id;
    if (_vpnUp && _activeNodeId == targetId && !_modernUp) {
      setState(() { _selected = index; _page = 'home'; });
      return;
    }
    if (_vpnUnmanaged) {
      setState(() => _vpnError = 'UNMANAGED_WIREGUARD_SERVICE');
      return;
    }
    if (!_vpnReady || !_wireGuardAllowed) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('موتور WireGuard یا دسترسی اشتراک آماده نیست.',
            'WireGuard engine or subscription access is unavailable.'))));
      setState(() => _vpnError = !_wireGuardAllowed
          ? 'WIREGUARD_NOT_ALLOWED'
          : 'WIREGUARD_NOT_INSTALLED_OR_ADMIN_REQUIRED');
      return;
    }

    // Validate the target and obtain only its authorized profile BEFORE
    // removing the working tunnel. A failed preflight keeps it running.
    setState(() { _vpnBusy = true; _vpnError = null; });
    try {
      await _requireVerifiedGuardIfRequested();
      final api = TenantApi.fromBuildConfig();
      final checks = await Future.wait<Object>([
        _vpnPolicy.load(widget.panel.namespace, widget.username),
        NativeVpnBridge.probe(),
        // The same fresh authenticated catalog is reused by bootstrap.
        // No extra catalog request is made after native readiness.
        api.loadSessionProtocolCatalog(
          panel: widget.panel, sessionToken: widget.sessionToken),
      ]);
      final policy = checks[0] as VpnPolicy;
      final capabilities = checks[1] as NativeVpnCapabilities;
      final native = await NativeVpnBridge.protocolReadiness(
        validatedCapabilities: capabilities,
      );
      final candidate = await ConnectionBootstrap(api: api).prepare(
        panel: widget.panel,
        sessionToken: widget.sessionToken,
        serverId: targetId,
        protocolCode: 'wireguard',
        policy: policy,
        capabilities: capabilities,
        nativeProtocols: native,
        currentAttemptCatalog: Future<PanelProtocolCatalog>.value(
            checks[2] as PanelProtocolCatalog),
      );
      final node = WindowsWireGuardController.configForSingleNode(
          candidate.profiles, targetId);
      if (!mounted) return;

      if (_modernTunnel.isRunning || _xrayProxy.isRunning || _sudokuProxy.isRunning ||
          _ciscoTunnel.isRunning ||
          _openVpnTunnel.hasChild || _l2tpTunnel.hasChild || _modernUp) {
        _stopModernTrafficMonitoring();
        if (_ciscoTunnel.isRunning) {
          await _ciscoTunnel.stop();
        } else if (_openVpnTunnel.hasChild) {
          await _openVpnTunnel.stop();
        } else if (_l2tpTunnel.hasChild) {
          await _l2tpTunnel.stop();
        } else if (_modernTunnel.isRunning) {
          await _modernTunnel.stop();
        }
        if (_xrayProxy.isRunning) await _xrayProxy.stop();
      if (_sudokuProxy.isRunning) await _sudokuProxy.stop();
      if (_mieruProxy.isRunning) await _mieruProxy.stop();
      if (_trusttunnelProxy.isRunning) await _trusttunnelProxy.stop();
      if (_awgServiceUp) {
        await _awg.stop();
        _awgServiceUp = false;
      }
        if (!mounted) return;
        setState(() {
          _modernUp = false;
          _modernProtocol = null;
          _modernNodeId = null;
          _publicIp = null;
        });
      }
      if (_vpnUp || _vpnCleanup) {
        await _vpn.stop();
        if (!mounted) return;
        // Never start a second tunnel until the native bridge confirms down.
        final stopped = await _vpn.status();
        if (stopped['state'] != 'down') {
          throw const FormatException('PREVIOUS_TUNNEL_NOT_STOPPED');
        }
        setState(() {
          _vpnUp = false;
          _vpnVerified = false;
          _vpnCleanup = false;
          _vpnRx = 0;
          _vpnTx = 0;
          _activeNodeId = null;
          _resetNetworkStats();
        });
      }
      final started = await _vpn.start(
        node: node,
        policy: policy,
        capabilities: capabilities,
        nativeProtocols: native,
      );
      if (!mounted) return;
      setState(() {
        _selected = index;
        // Keep the manually selected protocol/filter. The verified native
        // tunnel status already indicates that this connection is WireGuard.
        _autoFastest = false;
        _page = 'home';
        _vpnUp = started['state'] == 'interface_up' ||
            started['state'] == 'peer_verified';
        _vpnVerified = started['state'] == 'peer_verified' &&
            started['peerHandshakeVerified'] == true;
        _vpnRx = started['rxBytes'] is int ? started['rxBytes'] as int : 0;
        _vpnTx = started['txBytes'] is int ? started['txBytes'] as int : 0;
        _activeNodeId = targetId;
      });
      if (_vpnUp) _startNetworkStats();
    } catch (error) {
      if (mounted) setState(() => _vpnError = _errorText(error));
    } finally {
      if (mounted) setState(() => _vpnBusy = false);
    }
  }

  Timer? _previewTour;

  @override
  void dispose() {
    _macOsStatusTimer?.cancel();
    _previewTour?.cancel();
    _durationTicker?.cancel();
    _connectedSeconds.dispose();
    _modernHealthTimer?.cancel();
    _stopModernTrafficMonitoring();
    _modernTunnel.dispose();
    _xrayProxy.dispose();
    _sudokuProxy.dispose();
    _mieruProxy.dispose();
    _trusttunnelProxy.dispose();
    _resetNetworkStats();
    super.dispose();
  }


  bool get _wireGuardAllowed => widget.catalog?.entries.any((entry) =>
      entry.protocol.code == 'wireguard' && entry.selected &&
      entry.configRecordPresent) ?? false;

  String? get _selectedServerId {
    final servers = widget.servers?.servers;
    if (servers == null || servers.isEmpty || _selected < 0 ||
        _selected >= servers.length) { return null; }
    return servers[_selected].id;
  }

  String _errorText(Object error) {
    if (error is PlatformException) return error.code;
    if (error is TenantApiException) return error.message;
    if (error is ConnectionBootstrapException) return error.code;
    if (error is FormatException) return error.message;
    // Only display error categories; OS exception messages may contain local
    // paths, server addresses, or other secret-bearing process arguments.
    if (error is ProcessException) return 'VPN_NATIVE_PROCESS_LAUNCH_FAILED';
    if (error is FileSystemException) return 'VPN_PRIVATE_STORAGE_FAILED';
    if (error is SocketException) return 'VPN_NETWORK_UNAVAILABLE';
    if (error is HttpException) return 'VPN_HTTP_UNAVAILABLE';
    if (error is TimeoutException) return 'VPN_OPERATION_TIMEOUT';
    if (error is StateError) return 'NATIVE_ENGINE_UNAVAILABLE';
    if (error is ArgumentError || error is TypeError) {
      return 'VPN_PROFILE_RUNTIME_TYPE_ERROR';
    }
    return 'VPN_INTERNAL_UNEXPECTED_FAILURE';
  }

  @override
  void initState() {
    super.initState();
    _durationTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) _updateConnectionClock();
    });
    _dark = true; // Premium dark canvas is the only supported app appearance.
    if (widget.simulatorPreview) {
      _languageCode = 'fa';
      _page = const ['home', 'locations', 'settings', 'account'][
          widget.previewPage.clamp(0, 3).toInt()];
      // This tour is confined to the simulator-only alternate entry point.
      // The same dashboard layouts are used by authenticated clients.
      _previewTour = Timer.periodic(const Duration(seconds: 12), (_) {
        if (!mounted) return;
        setState(() {
          _page = const ['home', 'locations', 'settings', 'account'][
              (const ['home', 'locations', 'settings', 'account']
                  .indexOf(_page) + 1) % 4];
        });
      });
      return; // No network, VPN, or credential calls from an offline mock.
    }
    _restoreAppearance();
    unawaited(_restoreManualConnectionChoice());
    _refreshNativeReadiness();
    _refreshVpnStatus();
    if (Platform.isMacOS) {
      _macOsStatusTimer = Timer.periodic(const Duration(seconds: 7), (_) {
        unawaited(_refreshMacOsTunnelStatus());
      });
    }
    unawaited(_restoreCachedXrayInbounds());
    if (_isVitoryPlan) {
      if (_xrayAuthorized) unawaited(_loadXrayGroups(refresh: true));
      unawaited(_loadVitoryHysteriaNodes());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && (widget.servers?.servers.isNotEmpty ?? false)) {
        _probeAllNodes();
      }
    });
  }

  @override
  void didUpdateWidget(covariant TwinConnectLiveDashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // All tenants use the same dark UI; branded colors remain customizable.
    if (widget.simulatorPreview) return;
    final accountChanged = oldWidget.username != widget.username ||
        oldWidget.panel.namespace != widget.panel.namespace;
    if (accountChanged) {
      // A different login/tenant gets its own saved selection, while a
      // changing panel origin must never reset a customer's manual choice.
      ++_choiceRevision;
      _filter = 'all';
      _selected = 0;
      _explicitNodeId = null;
      _explicitXrayInboundId = null;
      _autoFastest = false;
      unawaited(_restoreManualConnectionChoice());
    }
    if (accountChanged ||
        oldWidget.panel.apiOrigin != widget.panel.apiOrigin) {
      ++_vitoryProfileRevision;
      _vitoryHysteriaNodeIds = null;
      _vitoryHysteriaLoading = false;
      _vitoryHysteriaRefreshPending = false;
      _vitoryHysteriaError = null;
      if (_isVitoryPlan) {
        unawaited(_loadVitoryHysteriaNodes(refresh: true));
      }
      _socks5AssignedNodeIds = null;
      _socks5NodesError = null;
      // No in-memory Xray credentials may cross tenants or accounts.
      _xrayGroups = const [];
      _xrayGroupsLoaded = false;
      _xrayGroupsError = null;
      _selectedXrayNodeId = null;
      _selectedXrayInboundId = null;
      _xrayInboundRtts.clear();
      unawaited(_restoreCachedXrayInbounds());
    } else if (oldWidget.servers != widget.servers ||
        oldWidget.catalog != widget.catalog ||
        oldWidget.plan != widget.plan) {
      // The first session inventory often arrives after the dashboard
      // initializes; retry restore once authorized nodes become available.
      // A node added to this account after the first fetch (including
      // Germany/USA/Finland) must trigger an actual refresh of the inbound
      // feed. Re-filtering the old in-memory groups cannot discover it.
      // This never changes credentials or connection state.
      if (_xrayAuthorized) {
        unawaited(_loadXrayGroups(refresh: true));
      }
      if (_isVitoryPlan) {
        unawaited(_loadVitoryHysteriaNodes(refresh: true));
      }
      _xrayGroups = _assignedXrayGroups(_xrayGroups);
      if (_xrayGroups.isEmpty && !_xrayGroupsLoaded) {
        unawaited(_restoreCachedXrayInbounds());
      }
    }
    if (oldWidget.servers != widget.servers) {
      // Inventories can reorder. Match the saved stable ID, not the old index.
      _alignSelectedNodeWithInventory();
      final ids = widget.servers?.servers.map((node) => node.id).toSet()
          ?? <String>{};
      _nodePings.removeWhere((id, value) => !ids.contains(id));
      _nodePingErrors.removeWhere((id, value) => !ids.contains(id));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _probeAllNodes();
      });
    }
  }

  Future<void> _refreshMacOsTunnelStatus() async {
    if (!Platform.isMacOS || !mounted || _macOsStatusRefreshing) return;
    _macOsStatusRefreshing = true;
    try {
      final hy2 = await _macHysteria.status();
      final tuic = await _macTuic.status();
      final anytls = await _macAnyTls.status();
      final naive = await _macNaive.status();
      final shadowtls = await _macShadowTls.status();
      final snell = await _macSnell.status();
      final socks5 = await _macSocks5.status();
      if (!mounted) return;
      const active = <String>{
        'connecting', 'os_connected_unverified', 'reasserting', 'disconnecting',
      };
      // Exactly one macOS manager is active; never show 'Disconnected'
      // because another protocol happens to be selected in the UI.
      final status = active.contains(hy2['state']) ? hy2
          : active.contains(tuic['state']) ? tuic
          : active.contains(anytls['state']) ? anytls
          : active.contains(naive['state']) ? naive
          : active.contains(shadowtls['state']) ? shadowtls
          : active.contains(snell['state']) ? snell
          : active.contains(socks5['state']) ? socks5
          : hy2['state'] != 'not_configured' ? hy2
          : tuic['state'] != 'not_configured' ? tuic
          : anytls['state'] != 'not_configured' ? anytls
          : naive['state'] != 'not_configured' ? naive
          : shadowtls['state'] != 'not_configured' ? shadowtls
          : snell['state'] != 'not_configured' ? snell : socks5;
      final next = status['state'] as String;
      if (next != _macOsTunnelState) {
        setState(() {
          _macOsTunnelState = next;
          // Apple's connected notification does not prove a working VPN.
          _vpnVerified = false;
        });
      }
    } catch (_) {
      // An unavailable OS status must never become a green Connected badge.
      if (mounted && _macOsTunnelState != 'status_unavailable') {
        setState(() => _macOsTunnelState = 'status_unavailable');
      }
    } finally {
      _macOsStatusRefreshing = false;
    }
  }

  Future<void> _refreshVpnStatus() async {
    if (Platform.isMacOS) {
      await _refreshMacOsTunnelStatus();
      return;
    }
    // Prevent method-channel calls from accumulating while Windows is busy.
    if (!Platform.isWindows || !mounted || _vpnBusy || _statusRefreshing) return;
    _statusRefreshing = true;
    final wasUp = _vpnUp;
    try {
      final status = await _vpn.status().timeout(const Duration(seconds: 8));
      if (!mounted) return;
      final nextUp = status['state'] == 'interface_up' ||
          status['state'] == 'peer_verified';
      final nextVerified = status['state'] == 'peer_verified' &&
          status['peerHandshakeVerified'] == true;
      final nextCleanup = status['state'] == 'needs_cleanup';
      final nextUnmanaged = status['state'] == 'unmanaged_service';
      final nextRx = status['rxBytes'] is int ? status['rxBytes'] as int : 0;
      final nextTx = status['txBytes'] is int ? status['txBytes'] as int : 0;
      // Avoid rebuilding the blurred dashboard when only polling unchanged data.
      if (nextUp != _vpnUp || nextVerified != _vpnVerified ||
          nextCleanup != _vpnCleanup || nextUnmanaged != _vpnUnmanaged ||
          nextRx != _vpnRx || nextTx != _vpnTx) {
        setState(() {
          _vpnUp = nextUp;
          _vpnVerified = nextVerified;
          _vpnCleanup = nextCleanup;
          _vpnUnmanaged = nextUnmanaged;
          _vpnRx = nextRx;
          _vpnTx = nextTx;
          if (nextUp) {
            _recordTraffic('wireguard', nextRx, nextTx);
          } else if (!_modernUp) {
            _clearTrafficSamples();
          }
          if (!nextUp && !_modernUp) _resetNetworkStats();
        });
      }
      // Query the independent official service even after a Windows/app
      // restart, so an owned service is never mistaken for a disconnected
      // account or silently started a second time.
      {
        try {
          final awg = await _awg.status();
          if (!mounted) return;
          final serviceUp = awg['state'] == 'interface_up' ||
              awg['state'] == 'peer_verified';
          final verified = awg['state'] == 'peer_verified' &&
              awg['peerHandshakeVerified'] == true;
          setState(() {
            _awgServiceUp = serviceUp;
            _awgUnmanaged = awg['state'] == 'unmanaged_service';
            if (_modernProtocol == 'amneziawg') {
              _modernUp = verified;
              _vpnRx = awg['rxBytes'] is int ? awg['rxBytes'] as int : 0;
              _vpnTx = awg['txBytes'] is int ? awg['txBytes'] as int : 0;
              if (!serviceUp) {
                _modernProtocol = null;
                _modernNodeId = null;
                _publicIp = null;
              }
            }
          });
        } catch (_) {
          // A status-query timeout is not proof the service stopped.
        }
      }
      if (_awgServiceUp && _networkTimer == null) _startNetworkStats();
      if (nextUp && (!wasUp || _networkTimer == null)) _startNetworkStats();
      if (nextUp && nextVerified && _publicIp == null) _readNetworkStats();
      // Native feature probe is expensive; do not repeat it every 12 seconds.
      if (_lastNativeReadyCheck == null ||
          DateTime.now().difference(_lastNativeReadyCheck!) >
              const Duration(minutes: 3)) {
        _refreshNativeReadiness();
      }
    } catch (_) {
      // A status timeout is not evidence that the tunnel disconnected.
      // Keep the last verified state, allowing navigation to stay responsive.
    } finally {
      _statusRefreshing = false;
    }
  }

  /// Device-only iOS path. Appetize can exercise the button but fails
  /// safely without an embedded, signed PacketTunnel and WireGuardKitGo.
  /// A successful OS start request is NOT a verified peer handshake.
  /// macOS has its own native channel; never run any Windows adapter on a
  /// Mac. This unsigned preview has no Apple-entitled Packet Tunnel provider.
  /// Keep the UI interactive and report the missing engine instead of
  /// silently ignoring Connect or claiming a connected session.
  Future<void> _toggleMacVpn() async {
    if (!Platform.isMacOS || _vpnBusy) return;
    setState(() { _vpnBusy = true; _vpnError = null; });
    try {
      final status = await _macVpn.status();
      if (const {'connecting', 'os_connected_unverified', 'reasserting'}
          .contains(status['state'])) {
        await _macVpn.stop();
        if (mounted) setState(() {
          _vpnUp = false;
          _vpnVerified = false;
          _macOsTunnelState = 'disconnecting';
          _activeNodeId = null;
        });
        unawaited(_refreshMacOsTunnelStatus());
        return;
      }
      final protocol = _filter == 'all' ? 'wireguard' : _filter;
      if (protocol == 'hysteria2' || protocol == 'tuic' ||
          protocol == 'anytls' || protocol == 'naive' ||
          protocol == 'shadowtls') {
        final entitled = widget.catalog?.entries.any((entry) =>
            entry.protocol.code == protocol && entry.selected &&
            entry.configRecordPresent) ?? false;
        if (!entitled) {
          throw const FormatException('PROTOCOL_NOT_INCLUDED_IN_SUBSCRIPTION');
        }
        final serverId = _selectedServerId;
        if (serverId == null ||
            widget.servers?.servers.any((server) => server.id == serverId)
                != true) {
          throw const FormatException('SELECT_MACOS_LIBBOX_SERVER');
        }
        final installed = protocol == 'tuic'
            ? await _macTuic.installation()
            : protocol == 'anytls'
                ? await _macAnyTls.installation()
                : protocol == 'naive'
                    ? await _macNaive.installation()
                    : protocol == 'shadowtls'
                        ? await _macShadowTls.installation()
                        : protocol == 'snell'
                            ? await _macSnell.installation()
                            : protocol == 'socks5'
                                ? await _macSocks5.installation()
                                : await _macHysteria.installation();
        if (installed['engineReady'] != true ||
            installed['packetFlowBridgeReady'] != true ||
            installed['inProcessLibboxBundled'] != true) {
          throw const FormatException('MACOS_LIBBOX_PACKET_FLOW_BRIDGE_MISSING');
        }
        final definition = VpnProtocols.byCode(protocol);
        if (definition == null) {
          throw const FormatException('MACOS_LIBBOX_PROTOCOL_UNAVAILABLE');
        }
        final response = await TenantApi.fromBuildConfig()
            .loadSessionNativeProfiles(
          panel: widget.panel,
          sessionToken: widget.sessionToken,
          protocol: definition,
          native: const NativeProtocolReadiness(
              supportedCodes: {'hysteria2', 'tuic', 'anytls', 'naive', 'shadowtls', 'snell', 'socks5'}),
        );
        final matches = response.items.where(
          (item) => item['node_id']?.toString() == serverId,
        ).toList(growable: false);
        if (matches.length != 1) {
          throw const FormatException('MACOS_LIBBOX_SERVER_PROFILE_MISSING');
        }
        if (protocol == 'tuic') {
          await _macTuic.start(
            profile: matches.single,
            namespace: widget.panel.namespace,
            account: widget.username,
          );
        } else if (protocol == 'anytls') {
          await _macAnyTls.start(
            profile: matches.single,
            namespace: widget.panel.namespace,
            account: widget.username,
          );
        } else if (protocol == 'naive') {
          await _macNaive.start(
            profile: matches.single,
            namespace: widget.panel.namespace,
            account: widget.username,
          );
        } else if (protocol == 'shadowtls') {
          await _macShadowTls.start(
            profile: matches.single,
            namespace: widget.panel.namespace,
            account: widget.username,
          );
        } else if (protocol == 'snell') {
          await _macSnell.start(
            profile: matches.single,
            namespace: widget.panel.namespace,
            account: widget.username,
          );
        } else if (protocol == 'socks5') {
          await _macSocks5.start(
            profile: matches.single,
            namespace: widget.panel.namespace,
            account: widget.username,
          );
        } else {
          await _macHysteria.start(
            profile: matches.single,
            namespace: widget.panel.namespace,
            account: widget.username,
          );
        }
        if (mounted) setState(() {
          _vpnUp = false;
          _vpnVerified = false;
          _macOsTunnelState = 'connecting';
          _activeNodeId = serverId;
        });
        unawaited(_refreshMacOsTunnelStatus());
        return;
      }
      if (protocol == 'mieru') {
        final entitled = widget.catalog?.entries.any((entry) =>
            entry.protocol.code == 'mieru' && entry.selected &&
            entry.configRecordPresent) ?? false;
        if (!entitled) {
          throw const FormatException('PROTOCOL_NOT_INCLUDED_IN_SUBSCRIPTION');
        }
        // Mieru requires its own signed in-process packet-flow bridge.
        // The official standalone core may be bundled but cannot start
        // a VPN until that bridge is installed and independently tested.
        final installed = await _macMieru.installation();
        if (installed['engineReady'] != true ||
            installed['packetFlowBridgeReady'] != true) {
          throw FormatException(installed['reason'] as String);
        }
        throw const FormatException('MACOS_MIERU_CONNECTION_NOT_VERIFIED');
      }
      if (protocol != 'wireguard') {
        throw const FormatException('MACOS_PROTOCOL_ENGINE_NOT_READY');
      }
      final serverId = _selectedServerId;
      if (serverId == null) {
        throw const FormatException('SELECT_WIREGUARD_SERVER');
      }
      // The macOS host bridge is independent of Windows protocol processes.
      // An unsigned preview never asserts a working Network Extension.
      final capabilities = await NativeVpnBridge.probe();
      if (!capabilities.engineReady || !capabilities.fullTunnel) {
        throw const FormatException('MACOS_PACKET_TUNNEL_NOT_INSTALLED');
      }
      final installed = await _macVpn.runtime();
      if (installed['engineReady'] != true) {
        throw FormatException(installed['reason'] is String
            ? installed['reason'] as String : 'MACOS_WIREGUARD_BACKEND_NOT_LINKED');
      }
      final api = TenantApi.fromBuildConfig();
      final checks = await Future.wait<Object>([
        _vpnPolicy.load(widget.panel.namespace, widget.username),
        api.loadSessionProtocolCatalog(
            panel: widget.panel, sessionToken: widget.sessionToken),
      ]);
      final policy = checks[0] as VpnPolicy;
      final native = await NativeVpnBridge.protocolReadiness(
          validatedCapabilities: capabilities);
      final candidate = await ConnectionBootstrap(api: api).prepare(
        panel: widget.panel,
        sessionToken: widget.sessionToken,
        serverId: serverId,
        protocolCode: 'wireguard',
        policy: policy,
        capabilities: capabilities,
        nativeProtocols: native,
        currentAttemptCatalog: Future<PanelProtocolCatalog>.value(
            checks[1] as PanelProtocolCatalog),
      );
      final profile = WindowsWireGuardController.configForSingleNode(
          candidate.profiles, serverId);
      await _macVpn.start(
        profile: profile.config,
        namespace: widget.panel.namespace,
        account: widget.username,
      );
      // OS acceptance does not prove a peer handshake or working Internet.
      if (mounted) setState(() {
        _vpnUp = false;
        _vpnVerified = false;
        _activeNodeId = serverId;
      });
    } catch (error) {
      if (mounted) setState(() => _vpnError = _errorText(error));
    } finally {
      if (mounted) setState(() => _vpnBusy = false);
    }
  }

  Future<void> _toggleIosVpn() async {
    if (!Platform.isIOS || _vpnBusy) return;
    setState(() { _vpnBusy = true; _vpnError = null; });
    try {
      final status = await _iosVpn.status();
      if (const {'connecting', 'os_connected_unverified', 'reasserting'}
          .contains(status['state'])) {
        await _iosVpn.stop();
        if (mounted) setState(() {
          _vpnUp = false;
          _vpnVerified = false;
          _activeNodeId = null;
        });
        return;
      }
      final protocol = _filter == 'all' ? 'wireguard' : _filter;
      if (protocol != 'wireguard') {
        throw const FormatException('IOS_PROTOCOL_ENGINE_NOT_INSTALLED');
      }
      final serverId = _selectedServerId;
      if (serverId == null) {
        throw const FormatException('SELECT_WIREGUARD_SERVER');
      }
      final installed = await _iosVpn.installation();
      if (installed['engineReady'] != true) {
        throw FormatException(installed['reason'] is String
            ? installed['reason'] as String : 'IOS_ENGINE_NOT_READY');
      }
      final api = TenantApi.fromBuildConfig();
      final checks = await Future.wait<Object>([
        _vpnPolicy.load(widget.panel.namespace, widget.username),
        NativeVpnBridge.probe(),
        api.loadSessionProtocolCatalog(
            panel: widget.panel, sessionToken: widget.sessionToken),
      ]);
      final policy = checks[0] as VpnPolicy;
      final capabilities = checks[1] as NativeVpnCapabilities;
      final native = await NativeVpnBridge.protocolReadiness(
          validatedCapabilities: capabilities);
      final candidate = await ConnectionBootstrap(api: api).prepare(
        panel: widget.panel,
        sessionToken: widget.sessionToken,
        serverId: serverId,
        protocolCode: 'wireguard',
        policy: policy,
        capabilities: capabilities,
        nativeProtocols: native,
        currentAttemptCatalog: Future<PanelProtocolCatalog>.value(
            checks[2] as PanelProtocolCatalog),
      );
      final profile = WindowsWireGuardController.configForSingleNode(
          candidate.profiles, serverId);
      await _iosVpn.start(
        profile: profile.config,
        namespace: widget.panel.namespace,
        account: widget.username,
        policy: policy,
      );
      // Do not call an OS-accepted start a connected VPN.
      if (mounted) setState(() {
        _vpnUp = false;
        _vpnVerified = false;
        _activeNodeId = serverId;
      });
    } catch (error) {
      if (mounted) setState(() => _vpnError = _errorText(error));
    } finally {
      if (mounted) setState(() => _vpnBusy = false);
    }
  }

  Future<void> _toggleVpn() async {
    if (_vpnBusy || !Platform.isWindows) return;
    if (_modernUp || _awgServiceUp || _modernTunnel.isRunning || _xrayProxy.isRunning || _sudokuProxy.isRunning ||
        _ciscoTunnel.isRunning || _openVpnTunnel.hasChild ||
        _l2tpTunnel.hasChild) {
      await _stopModernTunnel();
      return;
    }
    if (_filter != 'all' && !_protocolEntitled(_filter)) {
      setState(() => _vpnError = 'PROTOCOL_NOT_INCLUDED_IN_SUBSCRIPTION');
      return;
    }
    // "All" is a browsing filter, not a request to use unlicensed WG.
    if (_filter == 'all' && !_autoFastest &&
        !_protocolEntitled('wireguard')) {
      setState(() => _vpnError = 'SELECT_PROTOCOL_FOR_FASTEST');
      return;
    }
    if (_filter != 'all' && _filter != 'wireguard') {
      String? targetId = _selectedServerId;
      if (_autoFastest) {
        try {
          final best = await _fastestAuthorizedIndex(_filter);
          if (best == null) {
            throw const FormatException('NO_MEASURED_SERVER');
          }
          if (!mounted) return;
          targetId = widget.servers!.servers[best].id;
        } catch (error) {
          if (mounted) setState(() => _vpnError = _errorText(error));
          return;
        }
      }
      if (targetId == null) {
        setState(() => _vpnError = 'SELECT_MODERN_SERVER');
        return;
      }
      if (_filter == 'cisco') {
        await _startCiscoTunnel(targetId);
      } else if (_filter == 'openvpn') {
        await _startOpenVpnTunnel(targetId);
      } else if (_filter == 'l2tp') {
        await _startL2tpTunnel(targetId);
      } else if (_filter == 'v2ray') {
        await _startXrayTunnel(targetId);
      } else if (_filter == 'sudoku') {
        await _startSudokuTunnel(targetId);
      } else if (_filter == 'mieru') {
        await _startMieruTunnel(targetId);
      } else if (_filter == 'trusttunnel') {
        await _startTrustTunnel(targetId);
      } else if (_filter == 'amneziawg') {
        await _startAmneziaWgTunnel(targetId);
      } else if (SingBoxProfileValidator.supportsFamily(_filter)) {
        await _startModernTunnel(_filter, targetId);
      } else {
        setState(() => _vpnError = 'NATIVE_PROTOCOL_ENGINE_NOT_READY');
      }
      return;
    }
    if (_vpnUnmanaged) {
      setState(() => _vpnError = 'UNMANAGED_WIREGUARD_SERVICE');
      return;
    }
    if (!_vpnUp && !_vpnCleanup && (!_vpnReady || !_wireGuardAllowed ||
        (!_autoFastest && _selectedServerId == null) ||
        _filter != 'all' && _filter != 'wireguard')) {
      setState(() => _vpnError = !_wireGuardAllowed
          ? 'WIREGUARD_NOT_ALLOWED'
          : !_vpnReady ? 'WIREGUARD_NOT_INSTALLED_OR_ADMIN_REQUIRED'
          : 'SELECT_WIREGUARD_SERVER');
      return;
    }
    setState(() { _vpnBusy = true; _vpnError = null; });
    try {
      if (_vpnUp || _vpnCleanup) {
        await _vpn.stop();
        if (!mounted) return;
        setState(() {
          _vpnUp = false;
          _vpnVerified = false;
          _vpnCleanup = false;
          _vpnRx = 0;
          _vpnTx = 0;
          _activeNodeId = null;
          _resetNetworkStats();
        });
      } else {
        // Allow disconnect at any time, but never start a new WireGuard
        // session while requested OS-wide protection is unverified.
        await _requireVerifiedGuardIfRequested();
        String? selectedId = _selectedServerId;
        if (_autoFastest) {
          final best = await _fastestAuthorizedIndex('wireguard');
          if (best == null) {
            throw const FormatException('NO_MEASURED_SERVER');
          }
          if (!mounted) return;
          selectedId = widget.servers!.servers[best].id;
        }
        if (selectedId == null) {
          throw const FormatException('SELECT_WIREGUARD_SERVER');
        }
        // Policy storage and native OS readiness are independent.
        // Probe both concurrently, then reuse the SAME native capability
        // snapshot for the mandatory per-protocol readiness gate.
        final api = TenantApi.fromBuildConfig();
        final checks = await Future.wait<Object>([
          _vpnPolicy.load(widget.panel.namespace, widget.username),
          NativeVpnBridge.probe(),
          api.loadSessionProtocolCatalog(
            panel: widget.panel, sessionToken: widget.sessionToken),
        ]);
        final policy = checks[0] as VpnPolicy;
        final capabilities = checks[1] as NativeVpnCapabilities;
        final native = await NativeVpnBridge.protocolReadiness(
          validatedCapabilities: capabilities,
        );
        final candidate = await ConnectionBootstrap(api: api).prepare(
          panel: widget.panel,
          sessionToken: widget.sessionToken,
          serverId: selectedId,
          protocolCode: 'wireguard',
          policy: policy,
          capabilities: capabilities,
          nativeProtocols: native,
          currentAttemptCatalog: Future<PanelProtocolCatalog>.value(
              checks[2] as PanelProtocolCatalog),
        );
        final node = WindowsWireGuardController.configForSingleNode(
            candidate.profiles, selectedId);
        final status = await _vpn.start(
          node: node, policy: policy, capabilities: capabilities,
          nativeProtocols: native,
        );
        if (!mounted) return;
        setState(() {
          _vpnUp = status['state'] == 'interface_up' ||
              status['state'] == 'peer_verified';
          _vpnVerified = status['state'] == 'peer_verified' &&
              status['peerHandshakeVerified'] == true;
          _vpnRx = status['rxBytes'] is int ? status['rxBytes'] as int : 0;
          _vpnTx = status['txBytes'] is int ? status['txBytes'] as int : 0;
          _activeNodeId = selectedId;
        });
        if (_vpnUp) _startNetworkStats();
      }
    } catch (error) {
      if (mounted) {
        setState(() => _vpnError = _errorText(error));
        // A helper may time out after Windows has already removed the tunnel.
        // Reconcile with the actual service; never infer failure = connected.
        try {
          final actual = await _vpn.status().timeout(
            const Duration(seconds: 8));
          if (mounted) {
            final stillUp = actual['state'] == 'interface_up' ||
                actual['state'] == 'peer_verified';
            setState(() {
              _vpnUp = stillUp;
              _vpnVerified = actual['state'] == 'peer_verified' &&
                  actual['peerHandshakeVerified'] == true;
              _vpnCleanup = actual['state'] == 'needs_cleanup';
              if (!stillUp) {
                _activeNodeId = null;
                _resetNetworkStats();
              }
            });
          }
        } catch (_) {
          // Keep the last proven state if Windows cannot be queried.
        }
      }
    } finally {
      if (mounted) setState(() => _vpnBusy = false);
    }
  }

  String _languageCode = 'en';
  bool get _persian => _languageCode == 'fa';
  bool get _rtl => _languageCode == 'fa' || _languageCode == 'ar';
  bool _dark = true;
  static const _languagePreference = 'twinconnect_ui_language_v1';

  Future<void> _restoreAppearance() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final language = prefs.getString(_languagePreference);
      if (!mounted) return;
      setState(() {
        if (const {'fa','en','tr','ar','de','fr'}.contains(language)) {
          _languageCode = language!;
        }
      });
    } catch (_) {}
  }

  Future<void> _changeLanguage() async {
    final selected = await showTwinLanguagePicker(
      context: context,
      selectedCode: _languageCode,
      dark: _dark,
      rtl: _rtl,
      primary: BrandTheme.accent(widget.brand,
          _dark ? Brightness.dark : Brightness.light),
      accent: BrandTheme.secondaryAccent(widget.brand),
      title: tr('انتخاب زبان', 'Choose language'),
      subtitle: tr('زبان نمایش برنامه را انتخاب کنید',
          'Select your preferred display language'),
      note: tr('انتخاب شما برای دفعات بعد ذخیره می‌شود',
          'Your selection is saved for next time'),
    );
    if (selected == null || !mounted) return;
    setState(() => _languageCode = selected);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_languagePreference, selected);
    } catch (_) {}
  }


  String _page = 'home';
  // Only cache entitled SOCKS5 node IDs; never cache proxy credentials.
  Set<String>? _socks5AssignedNodeIds;
  bool _socks5NodesLoading = false;
  String? _socks5NodesError;

  Future<void> _refreshSocks5AvailableNodes() async {
    if (_socks5NodesLoading) return;
    final authorized = widget.catalog?.entries.any((entry) =>
        entry.protocol.code == 'socks5' && entry.selected &&
        entry.configRecordPresent) ?? false;
    if (!authorized) {
      if (mounted) setState(() {
        _socks5AssignedNodeIds = <String>{};
        _socks5NodesError = 'SOCKS5_NOT_INCLUDED_IN_SUBSCRIPTION';
      });
      return;
    }
    final username = widget.username;
    final namespace = widget.panel.namespace;
    setState(() {
      _socks5NodesLoading = true;
      _socks5NodesError = null;
    });
    try {
      final profiles = await TenantApi.fromBuildConfig()
          .loadSessionNativeProfiles(
        panel: widget.panel,
        sessionToken: widget.sessionToken,
        protocol: VpnProtocols.byCode('socks5')!,
        native: const NativeProtocolReadiness(supportedCodes: {'socks5'}),
      );
      final assigned = profiles.items
          .map((item) => item['node_id']?.toString())
          .whereType<String>().toSet();
      if (!mounted || widget.username != username ||
          widget.panel.namespace != namespace) return;
      final nodes = widget.servers?.servers ?? const <AppServer>[];
      final alreadyValid = _selected >= 0 && _selected < nodes.length &&
          assigned.contains(nodes[_selected].id);
      final firstValid = nodes.indexWhere((n) => assigned.contains(n.id));
      setState(() {
        _socks5AssignedNodeIds = assigned;
        _socks5NodesError = assigned.isEmpty
            ? 'SOCKS5_SERVER_PROFILE_MISSING' : null;
        if (_filter == 'socks5' && !_autoFastest &&
            _explicitNodeId == null && !alreadyValid &&
            firstValid >= 0) {
          // No manual server has ever been chosen for this account.
          _selected = firstValid;
        }
      });
    } catch (_) {
      if (mounted && widget.username == username &&
          widget.panel.namespace == namespace) {
        setState(() {
          _socks5AssignedNodeIds = null;
          _socks5NodesError = 'SOCKS5_SERVER_PROFILES_UNAVAILABLE';
        });
      }
    } finally {
      if (mounted && widget.username == username &&
          widget.panel.namespace == namespace) {
        setState(() => _socks5NodesLoading = false);
      }
    }
  }

  String _filter = 'all';
  String _search = '';
  int _selected = 0;
  String? _explicitNodeId;
  String? _explicitXrayInboundId;
  int _choiceRevision = 0;
  Future<void> _choiceWrites = Future<void>.value();

  String get _choiceAccountKey => ConnectionChoiceStore.key(
    namespace: widget.panel.namespace,
    username: widget.username,
  );

  /// Restore only the user's explicit choice, not an automatically chosen
  /// Fast Server or the most recently active tunnel. Never select a different
  /// node if a saved node is missing from a refreshed inventory.
  Future<void> _restoreManualConnectionChoice() async {
    if (widget.simulatorPreview) return;
    final account = _choiceAccountKey;
    final revision = _choiceRevision;
    ConnectionChoice? saved;
    try {
      saved = await ConnectionChoiceStore.load(account);
    } catch (_) {
      return; // A storage failure is never a reason to switch VPN servers.
    }
    if (!mounted || _choiceAccountKey != account ||
        _choiceRevision != revision || saved == null) return;
    final restored = saved;
    final nodes = widget.servers?.servers ?? const <AppServer>[];
    final selected = restored.nodeId == null
        ? _selected
        : nodes.indexWhere((node) => node.id == restored.nodeId);
    setState(() {
      _filter = restored.protocolCode;
      _explicitNodeId = restored.nodeId;
      _explicitXrayInboundId = restored.xrayInboundId;
      _selected = selected;
      if (restored.protocolCode == 'v2ray' && restored.nodeId != null) {
        _selectedXrayNodeId = restored.nodeId;
        _selectedXrayInboundId = restored.xrayInboundId;
      }
      _autoFastest = false;
    });
    if (restored.protocolCode == 'v2ray') unawaited(_loadXrayGroups());
    if (restored.protocolCode == 'socks5') {
      unawaited(_refreshSocks5AvailableNodes());
    }
  }

  /// Called *only* for explicit taps on a protocol, server or Xray inbound.
  /// Queue writes in click order so a delayed disk operation cannot replace
  /// the user's newest selection. Only IDs and protocol codes are persisted.
  void _persistManualConnectionChoice() {
    if (widget.simulatorPreview) return;
    ++_choiceRevision;
    final key = _choiceAccountKey;
    final choice = ConnectionChoice(
      protocolCode: _filter,
      nodeId: _explicitNodeId,
      xrayInboundId: _filter == 'v2ray' ? _explicitXrayInboundId : null,
    );
    _choiceWrites = _choiceWrites.catchError((Object _) {}).then((_) async {
      try {
        await ConnectionChoiceStore.save(key, choice);
      } catch (_) {
        // A failed local preference write must not interrupt the VPN.
      }
    });
  }

  void _alignSelectedNodeWithInventory() {
    if (_explicitNodeId == null) return;
    final nodes = widget.servers?.servers ?? const <AppServer>[];
    _selected = nodes.indexWhere((node) => node.id == _explicitNodeId);
  }

  final Set<int> _favorites = <int>{};
  // User-facing Xray inbounds remain distinct choices. Last validated
  // entries are stored in OS-encrypted short-lived display cache only.
  // A connection ALWAYS fetches fresh authorized profiles from the panel.
  final XrayInboundSecureCache _xrayCache = const XrayInboundSecureCache();
  List<XrayServerProfiles> _xrayGroups = const [];

  /// The panel's current category and subscription catalog decide which
  /// protocol chips can appear. Never display all 16 merely because those
  /// engines are compiled into TwinConnect.
  bool _protocolInPlan(String code) {
    if (widget.simulatorPreview) return true; // Offline layout fixture only.
    final plan = widget.plan;
    if (plan != null && !plan.permitsProtocol(code)) return false;
    // New panels return the editor's exact whitelist, independent of
    // whether this account's credential has been provisioned yet.
    if (plan?.allowedProtocolCodes != null) return true;
    // Older panels: show only account-authorized flags; never all 16.
    return widget.catalog?.entries.any(
        (entry) => entry.protocol.code == code && entry.selected) ?? false;
  }

  bool _protocolEntitled(String code) {
    if (!_protocolInPlan(code)) return false;
    if (widget.simulatorPreview) return true;
    return widget.catalog?.entries.any(
        (entry) => entry.protocol.code == code && entry.selected) ?? false;
  }

  bool get _xrayAuthorized => _protocolEntitled('v2ray') &&
      (widget.catalog?.entries.any((entry) =>
        entry.protocol.code == 'v2ray' && entry.configRecordPresent) ?? false);

  bool get _isVitoryPlan {
    if (widget.simulatorPreview) return false;
    final kind = widget.plan?.subscriptionType.trim().toLowerCase() ?? '';
    return kind.contains('ویتوری') ||
        kind.contains('vitory') || kind.contains('v2ray');
  }

  Set<String>? _vitoryHysteriaNodeIds;
  bool _vitoryHysteriaLoading = false;
  bool _vitoryHysteriaRefreshPending = false;
  String? _vitoryHysteriaError;
  int _vitoryProfileRevision = 0;

  /// Restrict Vitory's Hysteria node list to actual, syntactically valid
  /// per-account profiles. An inventory assignment alone is not sufficient.
  Future<void> _loadVitoryHysteriaNodes({bool refresh = false}) async {
    if (!_isVitoryPlan || !_protocolEntitled('hysteria2')) return;
    if (_vitoryHysteriaLoading) {
      if (refresh) _vitoryHysteriaRefreshPending = true;
      return;
    }
    if (!refresh && _vitoryHysteriaNodeIds != null) return;
    final revision = ++_vitoryProfileRevision;
    final username = widget.username;
    final namespace = widget.panel.namespace;
    final origin = widget.panel.apiOrigin;
    final token = widget.sessionToken;
    setState(() {
      _vitoryHysteriaLoading = true;
      _vitoryHysteriaError = null;
    });
    try {
      final response = await TenantApi.fromBuildConfig()
          .loadSessionNativeProfiles(
        panel: widget.panel,
        sessionToken: token,
        protocol: VpnProtocols.byCode('hysteria2')!,
        native: const NativeProtocolReadiness(
          supportedCodes: {'hysteria2'},
        ),
      );
      if (!mounted || revision != _vitoryProfileRevision ||
          username != widget.username ||
          namespace != widget.panel.namespace ||
          origin != widget.panel.apiOrigin ||
          token != widget.sessionToken) return;
      final allowed = widget.servers?.servers.map((s) => s.id).toSet()
          ?? <String>{};
      final available = <String>{};
      for (final item in response.items) {
        final id = item['node_id']?.toString();
        if (id == null || !allowed.contains(id)) continue;
        try {
          SingBoxProfileValidator.validateOutbound(
              protocolCode: 'hysteria2', item: item);
          available.add(id);
        } catch (_) {
          // Never advertise a server that the local transport validator
          // would reject when connecting.
        }
      }
      setState(() => _vitoryHysteriaNodeIds = available);
    } catch (_) {
      if (mounted && revision == _vitoryProfileRevision) {
        setState(() => _vitoryHysteriaError =
            'VITORY_HYSTERIA_PROFILES_UNAVAILABLE');
      }
    } finally {
      if (mounted && revision == _vitoryProfileRevision) {
        setState(() => _vitoryHysteriaLoading = false);
        if (_vitoryHysteriaRefreshPending) {
          _vitoryHysteriaRefreshPending = false;
          unawaited(_loadVitoryHysteriaNodes(refresh: true));
        }
      }
    }
  }

  bool _vitoryNodeHasProfile(String nodeId) {
    if (!_isVitoryPlan) return true;
    // Cached preview inbounds must not grant visibility to a Vitory
    // server after its live profile was revoked or unavailable.
    final hasXray = _xrayGroupsLoaded && _xrayGroupsError == null &&
        _inboundsForNode(nodeId).isNotEmpty;
    final hasHysteria = _vitoryHysteriaNodeIds?.contains(nodeId) ?? false;
    return VitoryServerVisibility.shows(
      protocolFilter: _filter,
      hasValidV2rayInbound: hasXray,
      hasValidHysteriaProfile: hasHysteria,
    );
  }

  List<XrayServerProfiles> _assignedXrayGroups(
      List<XrayServerProfiles> groups) {
    final allowed = widget.servers?.servers.map((s) => s.id).toSet()
        ?? <String>{};
    return List.unmodifiable(groups.where((g) =>
        allowed.contains(g.serverId) && g.inbounds.isNotEmpty));
  }

  Future<void> _restoreCachedXrayInbounds() async {
    if (!_xrayAuthorized) return;
    final username = widget.username;
    final namespace = widget.panel.namespace;
    final origin = widget.panel.apiOrigin;
    final previous = await _xrayCache.read(
      username: username, namespace: namespace, panelOrigin: origin);
    if (!mounted || !_xrayAuthorized ||
        widget.username != username ||
        widget.panel.namespace != namespace ||
        widget.panel.apiOrigin != origin ||
        _xrayGroupsLoaded || _xrayGroups.isNotEmpty || previous == null) return;
    final visible = _assignedXrayGroups(previous);
    if (visible.isEmpty) return;
    setState(() => _xrayGroups = visible);
  }
  bool _xrayGroupsLoading = false;
  bool _xrayGroupsLoaded = false;
  String? _xrayGroupsError;
  String? _selectedXrayInboundId;
  String? _selectedXrayNodeId;
  final Map<String, int?> _xrayInboundRtts = {};
  final Set<String> _xrayInboundsProbing = {};
  bool _xrayPingAllBusy = false;

  Future<void> _probeXrayInbound(XrayInboundProfile inbound) async {
    if (!Platform.isWindows || !mounted) return;
    final key = XrayInboundLatency.key(inbound);
    if (_xrayInboundsProbing.contains(key)) return;
    setState(() => _xrayInboundsProbing.add(key));
    final latency = await XrayInboundLatency.probe(inbound);
    if (!mounted) return;
    setState(() {
      _xrayInboundRtts[key] = latency;
      _xrayInboundsProbing.remove(key);
    });
  }

  Future<void> _probeAllXrayInbounds() async {
    if (_xrayPingAllBusy || !mounted) return;
    _xrayPingAllBusy = true;
    try {
      final inbounds = [
        for (final group in _xrayGroups) ...group.inbounds,
      ];
      // Limit parallel sockets to avoid saturating the user's network.
      for (var i = 0; i < inbounds.length && mounted; i += 6) {
        final last = i + 6 < inbounds.length ? i + 6 : inbounds.length;
        await Future.wait([
          for (var j = i; j < last; j++) _probeXrayInbound(inbounds[j]),
        ]);
      }
    } finally {
      _xrayPingAllBusy = false;
    }
  }

  Future<void> _loadXrayGroups({bool refresh = false}) async {
    if (_xrayGroupsLoading || (!refresh && _xrayGroupsLoaded)) return;
    if (!mounted) return;
    setState(() {
      _xrayGroupsLoading = true;
      _xrayGroupsError = null;
    });
    try {
      final username = widget.username;
      final namespace = widget.panel.namespace;
      final origin = widget.panel.apiOrigin;
      final token = widget.sessionToken;
      final response = await TenantApi.fromBuildConfig()
          .loadSessionNativeProfiles(
        panel: widget.panel,
        sessionToken: token,
        protocol: VpnProtocols.byCode('v2ray')!,
        native: const NativeProtocolReadiness(supportedCodes: {'v2ray'}),
      );
      if (!mounted || !_xrayAuthorized ||
          username != widget.username ||
          namespace != widget.panel.namespace ||
          origin != widget.panel.apiOrigin ||
          token != widget.sessionToken) return;
      final visible = _assignedXrayGroups(response.xrayServerGroups);
      setState(() {
        _xrayGroups = visible;
        _xrayGroupsLoaded = true;
        _xrayInboundRtts.clear();
      });
      // Never cache a rejected or empty response. A successful panel
      // refresh replaces previous display data without manufacturing inbounds.
      try {
        if (visible.isEmpty) {
          await _xrayCache.clear();
        } else {
          await _xrayCache.save(
            username: username, namespace: namespace,
            panelOrigin: origin, groups: visible);
        }
      } catch (_) {
        // Secure-storage availability must never block a live connection.
      }
      if (mounted) unawaited(_probeAllXrayInbounds());
    } catch (_) {
      if (!mounted) return;
      // Failed refresh retains already validated in-memory/cached choices.
      // Display cache never authorizes connection or substitutes live data.
      setState(() {
        _xrayGroupsError = 'XRAY_SERVER_PROFILES_UNAVAILABLE';
      });
    } finally {
      if (mounted) setState(() => _xrayGroupsLoading = false);
    }
  }

  List<XrayInboundProfile> _inboundsForNode(String nodeId) {
    for (final group in _xrayGroups) {
      if (group.serverId == nodeId) return group.inbounds;
    }
    return const [];
  }


  String _formatTransferBytes(int bytes) {
    if (bytes < 0) return '—';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  String _formatBytes(int bytes) {
    const gb = 1024 * 1024 * 1024;
    return '${(bytes / gb).toStringAsFixed(2)} GB';
  }

  String _expiryLabel() {
    final account = widget.account;
    if (account == null) return '—';
    if (account.expiresAt != null) {
      final date = account.expiresAt!.toLocal();
      return '${date.year}-${date.month.toString().padLeft(2, '0')}-'
          '${date.day.toString().padLeft(2, '0')}';
    }
    if (account.activationDurationDays != null &&
        account.activationDurationDays! > 0) {
      return tr('پس از اولین اتصال', 'Starts on first use');
    }
    return tr('نامحدود', 'Unlimited');
  }

  Color get purple => BrandTheme.accent(widget.brand,
      _dark ? Brightness.dark : Brightness.light);
  List<_DemoServer> get demoServers => [
    for (final server in widget.servers?.servers ?? const <AppServer>[])
      _DemoServer(
        server.countryCode,
        server.name,
        server.nodeOnline ? 'Online node' : 'Node status unknown',
        const [],
      ),
  ];
  _DemoServer? get selectedServer =>
      demoServers.isEmpty ? null :
      demoServers[_selected.clamp(0, demoServers.length - 1)];



  // Links always belong to the signed-in tenant. Never substitute a vendor
  // or unrelated reseller link when the owner hasn't configured an action.
  bool _openingTenantLink = false;

  String? _tenantLinkFromBrand(BrandPreview brand, String kind) =>
      switch (kind) {
        'support' => brand.telegramUrl,
        'renewal' => brand.renewalUrl,
        'website' => brand.websiteUrl,
        _ => null,
      };

  // Accept ordinary https URLs and Telegram usernames/links. Never launch
  // arbitrary URI schemes or localhost/private origins from panel settings.
  Uri? _safeTenantLink(String? raw, String kind) {
    if (raw == null || raw.trim().isEmpty) return null;
    var candidate = raw.trim();
    if (kind == 'support') {
      if (RegExp(r'^@[A-Za-z0-9_]{5,32}$').hasMatch(candidate)) {
        candidate = 'https://t.me/${candidate.substring(1)}';
      } else if (RegExp(r'^[A-Za-z0-9_]{5,32}$').hasMatch(candidate) &&
          !candidate.contains('.')) {
        candidate = 'https://t.me/$candidate';
      } else if (candidate.startsWith('t.me/') ||
          candidate.startsWith('telegram.me/')) {
        candidate = 'https://$candidate';
      }
    }
    final uri = Uri.tryParse(candidate);
    if (uri == null || uri.scheme != 'https' ||
        uri.host.isEmpty || !uri.host.contains('.') ||
        uri.userInfo.isNotEmpty || uri.hasFragment ||
        uri.host.endsWith('.local') ||
        uri.host.endsWith('.internal') ||
        uri.host.endsWith('.localhost') ||
        RegExp(r'^[0-9.]+$').hasMatch(uri.host)) {
      return null;
    }
    return uri;
  }

  Future<void> _openTenantLink(String kind, String label) async {
    if (_openingTenantLink) return;
    _openingTenantLink = true;
    try {
      // Login returned an authenticated brand; refresh for edits. If the
      // refresh fails, an already-authenticated URL can still be opened.
      var brand = widget.brand;
      try {
        final fresh = await TenantApi(vendorOrigin: widget.panel.apiOrigin)
            .loadSessionBrand(
          panel: widget.panel,
          sessionToken: widget.sessionToken,
        );
        if (fresh.namespace != widget.brand.namespace ||
            fresh.ownerType != widget.brand.ownerType ||
            (fresh.ownerType == 'reseller' &&
                (fresh.appUsernamePrefix != widget.brand.appUsernamePrefix ||
                    !widget.username.startsWith(fresh.appUsernamePrefix)))) {
          throw const FormatException('TENANT_BRAND_MISMATCH');
        }
        brand = fresh;
      } on FormatException {
        rethrow;
      } catch (_) {
        // Only use the original authenticated login brand, never a global URL.
      }
      final url = _safeTenantLink(_tenantLinkFromBrand(brand, kind), kind);
      if (url == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(tr(
              'لینک $label برای این اشتراک در تنظیمات برند اپ ثبت نشده است.',
              '$label is not configured in this account\'s App Brand Studio.',
            )),
          ));
        }
        return;
      }
      final launched = await launchUrl(url,
          mode: LaunchMode.externalApplication);
      if (!launched && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('بازکردن $label ممکن نشد.',
              'Unable to open $label in the browser.')),
        ));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('دریافت لینک $label از پنل ناموفق بود.',
              'Could not validate the $label link for this account.')),
        ));
      }
    } finally {
      _openingTenantLink = false;
    }
  }

  String tr(String fa, String en) =>
      AppStrings(Locale(_languageCode)).pick(fa, en);

  @override
  Widget build(BuildContext context) {
    // Every platform renders the same authenticated dashboard and tenant
    // theme. Only screen-size navigation and native engines differ.
    return MaterialApp(
      title: widget.brand.brandName,
      debugShowCheckedModeBanner: false,
      locale: Locale(_languageCode),
      supportedLocales: const [Locale('fa'), Locale('en'), Locale('tr'), Locale('ar'), Locale('de'), Locale('fr')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      themeMode: ThemeMode.dark,
      theme: BrandTheme.make(widget.brand, Brightness.light),
      darkTheme: BrandTheme.make(widget.brand, Brightness.dark),
      home: Builder(builder: _shell),
    );
  }

  Widget _shell(BuildContext context) {
    // Keep the authenticated desktop sidebar spacious; compact mode is only
    // for narrow windows where a full sidebar would crowd live connection cards.
    final wide = MediaQuery.sizeOf(context).width >= 980;
    final iosMobile = (Platform.isIOS || Platform.isAndroid) &&
        MediaQuery.sizeOf(context).width < 700;
    final ink = _dark ? const Color(0xFFE9F2F4) : const Color(0xFF223945);
    final sub = _dark ? const Color(0xFFABB4C9) : const Color(0xFF565D75);
    final line = _dark ? const Color(0xFF3A5461) : const Color(0xFFCCDDE2);
    // Both colors are tenant-managed in the main panel and reseller studio.
    // Keep explicit overrides for dark/light while the owner's palette remains
    // authoritative across the dashboard, cards and side navigation.
    final panel = BrandTheme.surface(widget.brand,
        _dark ? Brightness.dark : Brightness.light);
    final sidebar = BrandTheme.backgroundColor(widget.brand,
        _dark ? Brightness.dark : Brightness.light);

    Text txt(String s, {double size = 13, bool bold = false, Color? color,
        TextAlign? align}) => Text(
      s, textAlign: align, overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: color ?? ink, fontSize: size,
        fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
      ),
    );

    // Reusable frosted-glass surface for cards in both light and dark themes.
    // The blur samples only the background behind each translucent surface.
    Widget glassCard({
      required Widget child,
      double radius = 20,
      bool selected = false,
      EdgeInsetsGeometry padding = EdgeInsets.zero,
      Key? key,
    }) => TwinConnectGlassCard(
      key: key,
      dark: _dark,
      surfaceColor: panel,
      accentColor: purple,
      secondaryColor: BrandTheme.secondaryAccent(widget.brand),
      selected: selected,
      radius: radius,
      padding: padding,
      child: child,
    );

    Widget sideNav(String page, IconData icon, String title) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(17),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: Key('devNav_$page'),
              borderRadius: BorderRadius.circular(17),
              onTap: () => setState(() => _page = page),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 230),
                padding: EdgeInsets.symmetric(
                  horizontal: wide ? 17 : 9,
                  vertical: wide ? 16 : 13),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(17),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft, end: Alignment.bottomRight,
                    colors: _page == page
                        ? [purple.withValues(alpha: .52),
                           BrandTheme.secondaryAccent(widget.brand)
                               .withValues(alpha: .22)]
                        : [
                            (_dark ? Colors.white : purple)
                                .withValues(alpha: .16),
                            BrandTheme.secondaryAccent(widget.brand)
                                .withValues(alpha: .085),
                          ]),
                  border: Border.all(
                    color: _page == page
                        ? purple.withValues(alpha: .72)
                        : (_dark ? Colors.white : purple)
                            .withValues(alpha: .30)),
                  boxShadow: _page == page ? [
                    BoxShadow(color: purple.withValues(alpha: .30),
                      blurRadius: 22, spreadRadius: -4),
                  ] : const [],
                ),
                child: Row(
                  mainAxisAlignment: wide
                      ? MainAxisAlignment.start : MainAxisAlignment.center,
                  children: [
                    if (page == 'locations' && selectedServer != null)
                      Container(
                        key: const Key('selectedLocationFlag'),
                        width: wide ? 29 : 26,
                        height: wide ? 27 : 24,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          color: Colors.white.withValues(alpha: .10),
                          border: Border.all(
                            color: purple.withValues(alpha: .34))),
                        child: CountryFlag(selectedServer!.flag,
                          width: wide ? 23 : 21),
                      )
                    else
                      Icon(icon, color: _page == page
                          ? (_dark ? Colors.white : purple)
                          : (_dark ? const Color(0xFFD4E8EC)
                              : const Color(0xFF4B6472)),
                        size: wide ? 24 : 21),
                    if (wide) ...[
                      const SizedBox(width: 14),
                      Expanded(child: txt(title,
                        color: _page == page ? ink
                            : (_dark ? const Color(0xFFE0EEF0)
                                : const Color(0xFF334F5F)),
                        bold: true)),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    Widget sideBar() => Container(
      width: wide ? 258 : 74,
      padding: EdgeInsets.symmetric(
        horizontal: wide ? 17 : 7, vertical: 22),
      // Share the exact ambient gradient with the main connection view.
      // A solid sidebar fill previously made the menu look like another app.
      decoration: BoxDecoration(
        color: Colors.transparent,
        border: Border(left: BorderSide(
          color: line.withValues(alpha: .25))),
      ),
      child: Column(children: [
        Container(
          width: 42, height: 42,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [
              purple, BrandTheme.secondaryAccent(widget.brand)]),
            borderRadius: BorderRadius.circular(13),
          ),
          child: widget.brand.logoUrl != null &&
                  Uri.tryParse(widget.brand.logoUrl!)?.scheme == 'https'
            ? Image.network(widget.brand.logoUrl!, fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const Icon(
                  Icons.all_inclusive_rounded, color: Colors.white, size: 27))
            : const Icon(Icons.all_inclusive_rounded,
                color: Colors.white, size: 27),
        ),
        if (wide) ...[
          const SizedBox(height: 9),
          txt(widget.brand.brandName, size: 17, bold: true),
        ],
        const SizedBox(height: 38),
        sideNav('home', Icons.bolt_rounded, tr('اتصال سریع', 'Quick connect')),
        sideNav('locations', Icons.place_outlined, tr('مکان‌ها', 'Locations')),
        sideNav('settings', Icons.tune_rounded, tr('تنظیمات', 'Settings')),
        sideNav('account', Icons.person_outline_rounded, tr('حساب', 'Account')),
        const SizedBox(height: 9),
        if (wide)
          Container(
            key: const Key('tenantQuickLinks'),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
            decoration: BoxDecoration(
              color: (_dark ? Colors.white : purple)
                  .withValues(alpha: _dark ? .13 : .09),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: purple.withValues(alpha: .35)),
            ),
            child: Row(children: [
              for (final item in <({String id, IconData icon, String fa,
                  String en, String? url})>[
                (id: 'support', icon: Icons.support_agent_outlined,
                    fa: 'پشتیبانی', en: 'Support', url: widget.brand.telegramUrl),
                (id: 'renewal', icon: Icons.autorenew_rounded,
                    fa: 'تمدید', en: 'Renew', url: widget.brand.renewalUrl),
                (id: 'website', icon: Icons.language_rounded,
                    fa: 'سایت', en: 'Website', url: widget.brand.websiteUrl),
              ])
                Expanded(child: Tooltip(
                  message: tr(item.fa, item.en),
                  child: InkWell(
                    key: Key('tenantLink_${item.id}'),
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _openTenantLink(
                        item.id, tr(item.fa, item.en)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(item.icon, color: purple, size: 20),
                        const SizedBox(height: 5),
                        txt(tr(item.fa, item.en), size: 9, bold: true),
                      ]),
                    ),
                  ),
                )),
            ]),
          )
        else
          PopupMenuButton<String>(
            key: const Key('tenantQuickLinksCompact'),
            tooltip: tr('پشتیبانی و پیوندها', 'Support and links'),
            icon: Icon(Icons.open_in_new_rounded, color: purple),
            onSelected: (value) {
              if (value == 'support') {
                _openTenantLink('support',
                    tr('پشتیبانی', 'Support'));
              } else if (value == 'renewal') {
                _openTenantLink('renewal',
                    tr('تمدید', 'Renew'));
              } else if (value == 'website') {
                _openTenantLink('website',
                    tr('سایت', 'Website'));
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'support',
                  child: Text(tr('پشتیبانی', 'Support'))),
              PopupMenuItem(value: 'renewal',
                  child: Text(tr('تمدید', 'Renew'))),
              PopupMenuItem(value: 'website',
                  child: Text(tr('سایت', 'Website'))),
            ],
          ),
        const Spacer(),
        if (wide) glassCard(
          padding: const EdgeInsets.all(12),
          radius: 18,
          child: Column(children: [
            txt(widget.username, bold: true, size: 11),
            const SizedBox(height: 3),
            txt(tr('اشتراک فعال', 'Signed in'),
                color: sub, size: 10),
          ]),
        ),
        const SizedBox(height: 12),
        Tooltip(
          message: tr('انتخاب زبان', 'Choose language'),
          child: OutlinedButton(
            key: const Key('devLanguageToggle'),
            onPressed: _changeLanguage,
            style: OutlinedButton.styleFrom(
              minimumSize: Size(wide ? 124 : 46, 43),
              padding: EdgeInsets.symmetric(horizontal: wide ? 15 : 7),
              backgroundColor: purple.withValues(alpha: _dark ? .18 : .10),
              side: BorderSide(
                color: BrandTheme.secondaryAccent(widget.brand)
                  .withValues(alpha: .44)),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.language_rounded, size: 19,
                  color: _dark ? const Color(0xFF9EDAD5)
                    : const Color(0xFF3B7C8E)),
                if (wide) ...[
                  const SizedBox(width: 9),
                  Text(_languageCode.toUpperCase(),
                    style: TextStyle(
                      color: ink, fontWeight: FontWeight.w800,
                      letterSpacing: .6)),
                  const SizedBox(width: 3),
                  Icon(Icons.keyboard_arrow_down_rounded,
                    color: sub, size: 17),
                ],
              ],
            ),
          ),
        ),
        IconButton(
          key: const Key('devSettingsButton'),
          tooltip: tr('تنظیمات', 'Settings'),
          onPressed: () => setState(() => _page = 'settings'),
          icon: Icon(Icons.settings_outlined, color: sub),
        ),
      ]),
    );

    Widget smallPill(String s, {IconData? icon}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: purple.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: purple.withValues(alpha: 0.28))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon, color: purple, size: 15), const SizedBox(width: 6)],
        txt(s, color: _dark ? const Color(0xFFB2CED5)
            : const Color(0xFF376F86), size: 11),
      ]),
    );

    Widget powerCard({required Widget subscriptionContent}) => ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 21, sigmaY: 21),
        child: Container(
      key: const Key('liveConnectionStatus'),
      constraints: const BoxConstraints(minHeight: 413),
      padding: const EdgeInsets.fromLTRB(17, 18, 17, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(29),
        gradient: LinearGradient(
          begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: _dark
              ? [
                  const Color(0xFF203847).withValues(alpha: .48),
                  const Color(0xFF142B37).withValues(alpha: .34),
                  const Color(0xFF234B4B).withValues(alpha: .31),
                ]
              : [
                  const Color(0xFFFFFFFF).withValues(alpha: .97),
                  const Color(0xFFF8FBFC).withValues(alpha: .96),
                  const Color(0xFFF0F7F8).withValues(alpha: .96),
                ],
        ),
        border: Border.all(color: _dark
          ? const Color(0xFF7DA5B0).withValues(alpha: .31)
          : const Color(0xFFAFCDD3).withValues(alpha: .78)),
        boxShadow: [BoxShadow(
          color: _dark ? const Color(0xFF07151F).withValues(alpha: .24)
              : const Color(0xFF213F4B).withValues(alpha: .10),
          blurRadius: 38, spreadRadius: 2, offset: const Offset(0, 14)),
        ],
      ),
      child: Column(children: [
        // The primary indicator must reflect a verified tunnel, not simply
        // an adapter that Windows reports as enabled.
        AnimatedSwitcher(
          key: const Key('liveOnlineStatus'),
          duration: const Duration(milliseconds: 360),
          switchInCurve: Curves.easeOutBack,
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: .89, end: 1).animate(animation),
              child: child,
            ),
          ),
          child: Container(
            key: ValueKey<String>(_vpnBusy ? 'busy' :
                (_modernUp || _vpnVerified) ? 'online' :
                (_vpnUp || _vpnCleanup) ? 'unverified' : 'offline'),
            padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 10),
            decoration: BoxDecoration(
              color: (_modernUp || _vpnVerified)
                  ? const Color(0xFF16D6A4).withValues(alpha: .15)
                  : _vpnBusy ? purple.withValues(alpha: .16)
                  : sub.withValues(alpha: .11),
              border: Border.all(
                color: (_modernUp || _vpnVerified)
                    ? const Color(0xFF36E5BB).withValues(alpha: .60)
                    : _vpnBusy ? purple.withValues(alpha: .52)
                    : sub.withValues(alpha: .24),
              ),
              borderRadius: BorderRadius.circular(30),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(
                (_modernUp || _vpnVerified)
                    ? Icons.verified_rounded
                    : _vpnBusy ? Icons.sync_rounded
                    : (_vpnUp || _vpnCleanup)
                        ? Icons.shield_outlined : Icons.power_off_rounded,
                size: 18,
                color: (_modernUp || _vpnVerified)
                    ? const Color(0xFF36E5BB) : _vpnBusy ? purple : sub,
              ),
              const SizedBox(width: 9),
              txt((_modernUp || _vpnVerified)
                  ? tr('آنلاین هستید', 'You are online')
                  : _vpnBusy
                      ? tr('در حال اتصال...', 'Connecting...')
                      : (_vpnUp || _vpnCleanup)
                          ? tr('روشن؛ در انتظار تأیید', 'On; awaiting verification')
                          : tr('آفلاین هستید', 'You are offline'),
                  bold: true, size: 13),
            ]),
          ),
        ),
        const SizedBox(height: 9),
        if (widget.simulatorPreview)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: txt(tr('پیش‌نمایش — داده‌ها ساختگی هستند',
                'SIMULATOR PREVIEW — SAMPLE DATA'), size: 11),
          ),
        if (Platform.isIOS) ...[
          Text(
            tr('موتور VPN آیفون هنوز نصب و تأیید نشده است؛ ورود و دریافت اشتراک برقرار است، اما تونل فعال نیست.',
               'The iOS VPN engine is not installed and verified; login and subscription sync work, but no tunnel is active.'),
            key: const Key('iosVpnEngineUnavailableNotice'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11, color: Color(0xFFFFCA81)),
          ),
          const SizedBox(height: 9),
        ],
        // Real connection status drives the waves. Offline has no animation.
        TwinConnectWaveIndicator(
          key: const Key('liveConnectionDataFabric'),
          compact: Platform.isIOS || Platform.isAndroid,
          connected: _verifiedConnectionActive,
          connecting: _vpnBusy,
          dark: _dark,
          rxSamples: _rxHistory,
          txSamples: _txHistory,
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
            child: Container(
              width: 266,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: (_modernUp || _vpnVerified)
                    ? [const Color(0xFF277D69).withValues(alpha: .82),
                       const Color(0xFF69B69C).withValues(alpha: .68)]
                    : [
                      BrandTheme.connectionButton(widget.brand)
                        .withValues(alpha: .94),
                      BrandTheme.secondaryAccent(widget.brand)
                        .withValues(alpha: .74),
                      const Color(0xFF386579).withValues(alpha: .66),
                    ]),
                border: Border.all(
                  color: Colors.white.withValues(alpha: .49), width: 1.2),
                boxShadow: [BoxShadow(
                  color: purple.withValues(alpha: .22), blurRadius: 21)],
              ),
              child: FilledButton(
                key: const Key('liveConnectionControlsButton'),
                onPressed: _vpnBusy ? null : (Platform.isIOS
                    ? _toggleIosVpn : Platform.isMacOS
                    ? _toggleMacVpn : (Platform.isWindows ? _toggleVpn : null)),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(250, 59),
                  backgroundColor: Colors.transparent,
                  disabledBackgroundColor: Colors.white.withValues(alpha: .09),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14, vertical: 8),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18))),
                child: Row(children: [
                  Container(
                    width: 39, height: 39,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .16),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: .30))),
                    child: _vpnBusy
                      ? const Padding(
                          padding: EdgeInsets.all(11),
                          child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                      : Icon((_vpnUp || _modernUp || _macOsTunnelPresent)
                          ? Icons.stop_rounded : Icons.bolt_rounded,
                          color: Colors.white, size: 23),
                  ),
                  const SizedBox(width: 13),
                  Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_vpnBusy
                          ? tr('در حال اتصال', 'Connecting')
                          : (_vpnUp || _modernUp || _macOsTunnelPresent)
                            ? tr('قطع اتصال', 'Disconnect')
                            : tr('اتصال سریع', 'Connect now'),
                        style: const TextStyle(color: Colors.white,
                          fontSize: 15, fontWeight: FontWeight.w800)),

                    ],
                  )),
                  const Icon(Icons.chevron_right_rounded,
                    color: Colors.white, size: 22),
                ]),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        subscriptionContent,
        if (_vpnError != null) ...[
          const SizedBox(height: 8),
          Text(
            switch (_vpnError!) {
              'MACOS_PACKET_TUNNEL_NOT_INSTALLED' => tr(
                'افزونه امضاشده Packet Tunnel هنوز روی نسخه مک نصب نیست.',
                'The signed macOS Packet Tunnel extension is not installed yet.'),
              'MACOS_PROTOCOL_ENGINE_NOT_READY' => tr(
                'موتور این پروتکل هنوز برای مک آماده نشده است.',
                'The selected macOS protocol engine is not yet ready.'),
              'MACOS_VPN_CONNECTOR_NOT_LINKED' => tr(
                'اتصال بومی macOS هنوز به موتور واقعی VPN متصل نشده است.',
                'The native macOS VPN connector is not yet linked.'),
              'IOS_PACKET_TUNNEL_EXTENSION_MISSING' => tr(
                'افزونه Packet Tunnel هنوز در نسخه آیفون نصب نشده است.',
                'The iOS Packet Tunnel extension is not embedded yet.'),
              'IOS_ENGINE_NOT_RUNTIME_VERIFIED' => tr(
                'موتور محلی iOS هنوز اجرا و تأیید نشده است.',
                'The iOS local VPN engine is not yet runtime verified.'),
              'IOS_PROTOCOL_ENGINE_NOT_INSTALLED' => tr(
                'موتور این پروتکل هنوز روی iOS نصب نیست.',
                'This iOS protocol engine is not installed.'),
              'IOS_KEYCHAIN_PROFILE_STORE_FAILED' => tr(
                'ذخیره امن کانفیگ در Keychain ناموفق بود.',
                'Secure iOS Keychain profile storage failed.'),
              'IOS_VPN_START_REJECTED' => tr(
                'iOS درخواست شروع VPN را رد کرد.',
                'iOS rejected the VPN start request.'),
              'WIREGUARD_NOT_ALLOWED' => tr(
                'این اشتراک مجوز WireGuard ندارد.',
                'WireGuard is not enabled for this subscription.'),
              'WIREGUARD_NOT_INSTALLED_OR_ADMIN_REQUIRED' => tr(
                'WireGuard رسمی را نصب کرده و برنامه را با دسترسی مدیر اجرا کنید.',
                'Install official WireGuard and run this app as Administrator.'),
              'SELECT_WIREGUARD_SERVER' => tr(
                'لطفاً یک سرور انتخاب کنید.',
                'Please select a server.'),
              'SELECT_MODERN_SERVER' => tr(
                'لطفاً یک سرور انتخاب کنید.',
                'Please select a server.'),
              'L2TP_NATIVE_START_FAILED' => tr(
                'شروع اتصال L2TP ویندوز ناموفق بود.',
                'Windows L2TP could not start.'),
              'L2TP_IPSEC_NEGOTIATION_FAILED' => tr(
                'مذاکره IPsec با سرور ناموفق بود.',
                'IPsec negotiation with the server failed.'),
              'L2TP_LOGIN_REJECTED' => tr(
                'نام کاربری یا رمز L2TP اشتباه است.',
                'L2TP authentication was rejected.'),
              'L2TP_SERVER_UNREACHABLE' => tr(
                'سرور L2TP یا UDP 500/4500 در دسترس نیست.',
                'L2TP server or UDP ports 500/4500 are unreachable.'),
              'L2TP_EGRESS_NOT_VERIFIED' => tr(
                'IP خروجی L2TP تأیید نشد.',
                'L2TP internet egress was not verified.'),
              'L2TP_CONNECT_TIMEOUT' => tr(
                'زمان اتصال L2TP به پایان رسید.',
                'L2TP connection timed out.'),
              'L2TP_HEALTH_DEGRADED' => tr(
                'اتصال L2TP پایدار نیست.',
                'L2TP tunnel health has degraded.'),
              'L2TP_HEALTH_PROBE_UNAVAILABLE' => tr(
                'وضعیت اتصال L2TP در ویندوز برقرار است، ولی بررسی IP اینترنت از دو سرویس ناموفق بود.',
                'Windows L2TP remains present, but both internet IP checks failed.'),
              'L2TP_ROUTE_BYPASS_DETECTED' => tr(
                'IP خروجی به IP قبل از اتصال برگشته؛ مسیر L2TP احتمالاً دور زده شده است.',
                'Public IP returned to the pre-VPN address; L2TP routing may have been bypassed.'),
              'L2TP_RAS_STATUS_UNAVAILABLE' => tr(
                'بررسی وضعیت L2TP در ویندوز پاسخ نداد.',
                'Windows RAS did not return an L2TP status.'),
              'L2TP_RAS_DISCONNECTED' => tr(
                'ویندوز اتصال L2TP را قطع‌شده گزارش می‌کند.',
                'Windows reports that the L2TP connection was disconnected.'),
              'L2TP_DISCONNECT_PENDING' => tr(
                'قطع اتصال L2TP هنوز کامل نشده است.',
                'Windows L2TP disconnect is pending.'),
              'OPENVPN_ENGINE_NOT_INSTALLED' => tr(
                'موتور OpenVPN همراه نصب این نسخه آماده نیست.',
                'The OpenVPN engine was not installed with this version.'),
              'OPENVPN_ENGINE_START_FAILED' => tr(
                'موتور OpenVPN هنگام شروع اتصال خطا داد.',
                'OpenVPN failed during tunnel initialization.'),
              'OPENVPN_AUTH_REJECTED' => tr(
                'احراز هویت OpenVPN توسط سرور رد شد.',
                'OpenVPN authentication was rejected by the server.'),
              'OPENVPN_CERTIFICATE_REJECTED' => tr(
                'اعتبار گواهی OpenVPN تأیید نشد.',
                'OpenVPN certificate validation failed.'),
              'OPENVPN_ADAPTER_UNAVAILABLE' => tr(
                'آداپتور شبکه OpenVPN در ویندوز در دسترس نیست. نصب درایور را بررسی کنید.',
                'OpenVPN network adapter is unavailable. Check the driver installation.'),
              'OPENVPN_PERMISSION_DENIED' => tr(
                'ویندوز اجازه اجرای کامل OpenVPN را نداد. برنامه را با دسترسی مدیر اجرا کنید.',
                'Windows denied OpenVPN permissions. Run TwinConnect as Administrator.'),
              'OPENVPN_OPTIONS_INVALID' => tr(
                'موتور OpenVPN تنظیمات دریافتی را نپذیرفت.',
                'OpenVPN rejected the supplied configuration options.'),
              'OPENVPN_ENDPOINT_DNS_FAILED' => tr(
                'نام دامنه سرور OpenVPN در ویندوز قابل شناسایی نیست.',
                'Windows could not resolve the OpenVPN server hostname.'),
              'OPENVPN_ROUTE_FAILED' => tr(
                'مسیر شبکه OpenVPN در ویندوز اعمال نشد.',
                'Windows could not install the OpenVPN network route.'),
              'OPENVPN_DEPENDENCY_MISSING' => tr(
                'فایل یا کتابخانه موردنیاز OpenVPN در ویندوز نصب نیست.',
                'A required OpenVPN DLL or runtime dependency is missing.'),
              'OPENVPN_INVALID_BINARY_ARCHITECTURE' => tr(
                'نسخه فایل اجرایی OpenVPN با معماری ویندوز سازگار نیست.',
                'The OpenVPN executable is incompatible with this Windows architecture.'),
              'OPENVPN_NATIVE_CRASH' => tr(
                'موتور OpenVPN با خطای داخلی ویندوز متوقف شد.',
                'OpenVPN crashed with a native Windows access violation.'),
              'OPENVPN_DLL_INITIALIZATION_FAILED' => tr(
                'کتابخانه‌های OpenVPN هنگام شروع بارگذاری نشدند.',
                'OpenVPN could not initialize its native DLLs.'),
              'OPENVPN_PROCESS_INTERRUPTED' => tr(
                'اجرای OpenVPN توسط ویندوز یا یک برنامه دیگر متوقف شد.',
                'OpenVPN was interrupted by Windows or another process.'),
              'OPENVPN_PROCESS_EXITED' => tr(
                'موتور OpenVPN قبل از تأیید اتصال بسته شد.',
                'OpenVPN exited before the connection was verified.'),
              'OPENVPN_EGRESS_NOT_VERIFIED' => tr(
                'آدرس خروجی OpenVPN تغییر نکرد؛ اتصال تأیید نشده است.',
                'OpenVPN egress did not change; connection is unverified.'),
              'OPENVPN_HEALTH_DEGRADED' => tr(
                'مسیر شبکه OpenVPN پاسخ معتبر نمی‌دهد.',
                'OpenVPN route health is degraded.'),
              'SUDOKU_OR_TUN_ENGINE_UNAVAILABLE' => tr(
                'موتور رسمی سودوکو یا موتور تونل ویندوز در این نسخه وجود ندارد.',
                'Sudoku core or the Windows tunnel engine is unavailable.'),
              'SUDOKU_ENGINE_NOT_BUNDLED' => tr(
                'فایل اجرایی سودوکو همراه برنامه نصب نشده است.',
                'The official Sudoku executable is missing from this build.'),
              'SUDOKU_SERVER_PROFILE_MISSING' => tr(
                'کانفیگ سودوکو برای این سرور در اشتراک پیدا نشد.',
                'No Sudoku profile was delivered for this server.'),
              'SUDOKU_PROFILE_NOT_READY' => tr(
                'کانفیگ سودوکو معتبر نیست یا هنوز برای اتصال آماده نشده است.',
                'Sudoku configuration is invalid or not ready yet.'),
              'SUDOKU_ENDPOINT_DNS_UNAVAILABLE' => tr(
                'آدرس سرور سودوکو به IP عمومی معتبر تبدیل نشد.',
                'The Sudoku endpoint did not resolve to a valid public IPv4.'),
              'SUDOKU_PRIVATE_CONFIG_STAGE_FAILED' => tr(
                'ویندوز اجازه ساخت فایل موقت حفاظت‌شده سودوکو را نداد.',
                'Windows could not securely stage the temporary Sudoku configuration.'),
              'SUDOKU_PROCESS_GUARD_UNAVAILABLE' => tr(
                'محافظ پردازش سودوکو در ویندوز فعال نشد؛ اتصال برای امنیت متوقف شد.',
                'The native Sudoku process guard failed; connection was stopped.'),
              String status when status.startsWith('SUDOKU_CORE_EXIT_CODE_') => tr(
                'موتور سودوکو متوقف شد (کد خروج 0x${status.substring('SUDOKU_CORE_EXIT_CODE_'.length)})؛ تونل به‌صورت امن قطع شد.',
                'Sudoku exited with Windows code 0x${status.substring('SUDOKU_CORE_EXIT_CODE_'.length)}; the tunnel was closed safely.'),
              'SUDOKU_CONFIG_STAGE_TIMEOUT' => tr(
                'ویندوز هنگام آماده‌سازی امن کانفیگ سودوکو پاسخ نداد.',
                'Windows timed out while staging the protected Sudoku config.'),
              'SUDOKU_PROCESS_START_TIMEOUT' => tr(
                'اجرای موتور Sudoku در ویندوز بیش از حد طول کشید.',
                'Windows timed out while starting the Sudoku executable.'),
              'SUDOKU_PROCESS_GUARD_TIMEOUT' => tr(
                'محافظ پردازش سودوکو در ویندوز به‌موقع پاسخ نداد.',
                'Windows timed out while attaching the Sudoku process guard.'),
              'SUDOKU_BASELINE_IP_TIMEOUT' => tr(
                'بررسی IP اینترنت پیش از راه‌اندازی تونل پاسخ نداد؛ اتصال برای امنیت متوقف شد.',
                'Direct pre-VPN public IP check timed out; no tunnel was enabled.'),
              'SUDOKU_CORE_EXITED' => tr(
                'موتور سودوکو متوقف شد؛ تونل نیز برای جلوگیری از نشتی قطع شد.',
                'The Sudoku core stopped; the VPN tunnel was closed safely.'),
              'SUDOKU_LOCAL_PORT_CONFLICT' => tr(
                'پورت محلی سودوکو اشغال است؛ برنامه دیگری از آن استفاده می‌کند.',
                'Sudoku local listener port is already in use.'),
              'SUDOKU_CORE_ACCESS_DENIED' => tr(
                'ویندوز دسترسی لازم برای اجرای موتور سودوکو را نداد.',
                'Windows denied access to the Sudoku process or configuration.'),
              'SUDOKU_CONFIG_LOAD_FAILED' => tr(
                'موتور سودوکو نتوانست کانفیگ حفاظت‌شده را بخواند.',
                'Sudoku could not load its protected configuration.'),
              'SUDOKU_KEY_REJECTED' => tr(
                'موتور سودوکو کلید کانفیگ دریافت‌شده را نپذیرفت.',
                'Sudoku rejected the delivered profile key.'),
              'SUDOKU_CORE_EXITED_CLEANLY' => tr(
                'موتور سودوکو بدون درخواست کاربر به‌صورت عادی بسته شد؛ تونل قطع شد.',
                'Sudoku exited cleanly without a user request; VPN was disconnected.'),

              'SUDOKU_LOOPBACK_PROXY_UNAVAILABLE' => tr(
                'پروکسی محلی سودوکو بعد از اجرای موتور آماده نشد.',
                'Sudoku local SOCKS5 proxy did not become ready.'),
              'SUDOKU_REMOTE_EGRESS_UNVERIFIED' => tr(
                'ارتباط واقعی سودوکو با سرور تأیید نشد؛ اینترنت از آن عبور نکرد.',
                'Sudoku remote handshake/HTTPS egress could not be verified.'),
              'MIERU_SERVER_ADDRESS_INVALID' => tr(
                'آدرس IP یا دامنه سرور Mieru در کانفیگ نامعتبر است.',
                'The Mieru profile contains an invalid server IP/domain.'),
              'MIERU_SERVER_DOMAIN_INVALID' => tr(
                'نام دامنه Mieru در کانفیگ معتبر نیست.',
                'Mieru profile has an invalid domain name.'),
              'MIERU_SERVER_DNS_UNAVAILABLE' => tr(
                'دامنه Mieru پیش از اتصال به IP عمومی معتبر تبدیل نشد.',
                'Mieru domain could not resolve to a safe public IPv4 before VPN.'),
              'MIERU_SERVER_BINDINGS_INVALID' => tr(
                'فهرست پورت‌های سرور Mieru معتبر نیست.',
                'The Mieru server port bindings are invalid.'),
              'MIERU_BINDING_INVALID' => tr(
                'یکی از پورت‌های TCP/UDP کانفیگ Mieru نامعتبر است.',
                'A Mieru TCP/UDP port or port range is invalid.'),
              'MIERU_SERVER_PROFILE_MISSING' => tr(
                'کانفیگ Mieru برای سرور انتخابی در اشتراک پیدا نشد.',
                'No Mieru account profile was delivered for this server.'),
              'MIERU_OR_TUN_ENGINE_UNAVAILABLE' => tr(
                'موتور Mieru یا موتور تونل ویندوز همراه برنامه نصب نشده است.',
                'Mieru engine or the Windows tunnel engine is not bundled.'),
              'TRUSTTUNNEL_DEEPLINK_INVALID' => tr(
                'لینک TrustTunnel تحویل‌شده از پنل معتبر نیست.',
                'TrustTunnel deep link from the panel is invalid.'),
              'TRUSTTUNNEL_CERT_INVALID' => tr(
                'گواهی TLS در کانفیگ TrustTunnel نامعتبر است.',
                'TrustTunnel certificate payload is invalid.'),
              'TRUSTTUNNEL_ENDPOINT_DNS_UNAVAILABLE' => tr(
                'آدرس سرور TrustTunnel به IP عمومی معتبر تبدیل نشد.',
                'TrustTunnel endpoint did not resolve to a safe public IP.'),
              'TRUSTTUNNEL_REMOTE_EGRESS_UNVERIFIED' => tr(
                'پراکسی TrustTunnel نتوانست عبور واقعی اینترنت را تأیید کند.',
                'TrustTunnel SOCKS5 internet egress verification failed.'),
              'TRUSTTUNNEL_ENGINE_NOT_BUNDLED' => tr(
                'موتور رسمی TrustTunnel در این نسخه وجود ندارد.',
                'The official TrustTunnel Windows engine is not bundled.'),
              'AWG_NODE_PROFILE_MISSING' => tr(
                'کانفیگ AmneziaWG برای سرور انتخابی وجود ندارد.',
                'No AmneziaWG profile was delivered for this server.'),
              'AWG_CONFIG_MISSING' => tr(
                'کانفیگ AmneziaWG ناقص یا نامعتبر است.',
                'The AmneziaWG configuration is missing or invalid.'),
              'AWG_OBFUSCATION_MISSING' => tr(
                'پارامترهای اختصاصی AmneziaWG در کانفیگ موجود نیستند.',
                'AmneziaWG obfuscation parameters are missing.'),
              'AWG_OBFUSCATION_INVALID' => tr(
                'مقادیر اختصاصی AmneziaWG معتبر نیستند.',
                'AmneziaWG obfuscation values are invalid.'),
              'AWG_ADMIN_OR_TUNNEL_CONFLICT' => tr(
                'برای AmneziaWG دسترسی مدیر لازم است یا تونل دیگری فعال است.',
                'AmneziaWG needs Administrator access or another tunnel is running.'),
              'AWG_START_FAILED' => tr(
                'سرویس رسمی AmneziaWG در ویندوز راه‌اندازی نشد.',
                'The official AmneziaWG service could not start.'),
              'NATIVE_PROTOCOL_ENGINE_NOT_READY' => tr(
                'موتور مستقل این پروتکل هنوز آماده نیست.',
                'This protocol requires a native engine that is not ready yet.'),
              'SINGBOX_NATIVE_TUN_NOT_READY' => tr(
                'آزمایش پروکسی انجام می‌شود؛ VPN سراسری هنوز فعال نیست.',
                'Proxy check is available; system VPN is not enabled.'),
              'UNMANAGED_WIREGUARD_SERVICE' => tr(
                'سرویس WireGuard متعلق به برنامه نیست؛ تغییری ایجاد نشد.',
                'WireGuard service is not managed by this app.'),
              'SOCKS5_NOT_INCLUDED_IN_SUBSCRIPTION' => tr(
                'SOCKS5 برای این اشتراک فعال نیست.',
                'SOCKS5 is not enabled for this subscription.'),
              'SOCKS5_SERVER_PROFILE_MISSING' => tr(
                'برای این اشتراک سرور SOCKS5 تحویل نشده است.',
                'No SOCKS5 server was delivered for this account.'),
              'SOCKS5_SERVER_PROFILES_UNAVAILABLE' => tr(
                'دریافت فهرست سرورهای SOCKS5 ناموفق بود.',
                'Could not load authorized SOCKS5 nodes.'),
              'SOCKS5_ACCOUNT_AUTH_INVALID' => tr(
                'نام کاربری یا رمز SOCKS5 نامعتبر است.',
                'SOCKS5 credentials are missing or invalid.'),
              'SOCKS5_VERSION_INVALID' => tr(
                'نسخه تحویلی SOCKS5 معتبر نیست.',
                'Delivered SOCKS5 version is invalid.'),
              'SOCKS5_TCP_TRANSPORT_REQUIRED' => tr(
                'این پروفایل SOCKS5 اتصال TCP لازم را ندارد.',
                'This SOCKS5 profile does not support TCP CONNECT.'),
              'SINGBOX_SERVER_TRANSPORT_UNREACHABLE' => tr(
                'آزمایش اولیه ارتباط پروتکل با سرور موفق نبود؛ اتصال جدید برقرار نشد.',
                'Selected protocol failed the transport preflight; no new connection was established.'),
              'SINGBOX_ENDPOINT_DNS_POISONED' => tr(
                'DNS آدرس خصوصی یا نامعتبر برای سرور برگرداند. پاسخ شبکه محلی مشکوک است.',
                'DNS returned a private address for the VPN endpoint; local DNS may be filtered.'),
              'SINGBOX_ENDPOINT_DNS_UNAVAILABLE' => tr(
                'نام دامنه سرور قبل از اتصال VPN قابل تبدیل به IP نبود.',
                'Could not resolve VPN server domain before starting the tunnel.'),
              'SINGBOX_TUN_INTERNET_UNREACHABLE' => tr(
                'تونل اجرا شد اما درخواست اینترنت از مسیر آن پاسخ نگرفت؛ اتصال تأیید نشد.',
                'TUN started but the internet test failed; connection not verified.'),
              'SINGBOX_TUN_HEALTH_DEGRADED' => tr(
                'کیفیت مسیر اتصال کاهش یافته؛ اینترنت را بررسی کنید.',
                'VPN route health degraded; check internet connectivity.'),
              'SINGBOX_TUN_ROUTE_NOT_VERIFIED' => tr(
                'IP اینترنت تغییر نکرد؛ مسیر TUN تأیید نشد و اتصال متوقف شد.',
                'Public IP did not change; TUN routing could not be verified.'),
              'SINGBOX_PROCESS_EXITED' => tr(
                'موتور اتصال قبل از تأیید متوقف شد.',
                'Connection engine stopped before verification.'),
              'SINGBOX_TUN_CONFIG_INVALID' => tr(
                'کانفیگ این پروتکل برای موتور ویندوز معتبر نیست.',
                'This protocol configuration was rejected by the Windows engine.'),
              'SINGBOX_TUN_ADAPTER_DOWN' => tr(
                'آداپتور مجازی ساخته شده ولی فعال نشده است؛ درایور TUN را بررسی کنید.',
                'TUN adapter exists but is not up; inspect the TUN driver.'),
              'SINGBOX_TUN_NATIVE_INSPECTION_FAILED' => tr(
                'ویندوز اجازه بررسی مستقیم وضعیت آداپتور را نداد؛ آزمایش مسیر اینترنت ادامه دارد.',
                'Windows native adapter inspection unavailable; internet route testing continues.'),
              'SINGBOX_TUN_ADAPTER_MISSING' => tr(
                'آداپتور TwinConnectSB ساخته نشد؛ درایور یا مجوز ویندوز را بررسی کنید.',
                'TwinConnectSB adapter was not created; check Windows driver and permissions.'),
              'SINGBOX_TUN_NOT_PREFERRED' => tr(
                'آداپتور VPN ساخته شده اما ویندوز اینترنت را از مسیر دیگری می‌فرستد؛ احتمال تداخل VPN یا اولویت مسیر شبکه وجود دارد.',
                'VPN adapter is present, but Windows is routing via another interface; another VPN or route priority may be interfering.'),
              'SINGBOX_TUN_DEFAULT_ROUTE_MISSING' => tr(
                'آداپتور ساخته شد، اما مسیر اینترنت از آن عبور نمی‌کند.',
                'TUN adapter exists but its default internet route is missing.'),
              'SINGBOX_TUN_ROUTE_INSPECTION_FAILED' => tr(
                'وضعیت مسیر شبکه ویندوز قابل بررسی نبود.',
                'Could not inspect Windows TUN routes.'),
              'SINGBOX_TUN_DRIVER_ERROR' => tr(
                'درایور رابط TUN در ویندوز راه‌اندازی نشد.',
                'Windows TUN driver failed to start.'),
              'SINGBOX_TUN_PERMISSION_DENIED' => tr(
                'دسترسی مدیریت برای راه‌اندازی TUN کافی نیست.',
                'Administrator permission required for TUN setup.'),
              'SINGBOX_TUN_ROUTE_INSTALL_FAILED' => tr(
                'ویندوز نتوانست مسیر شبکه TUN را نصب کند.',
                'Windows failed to install TUN routes.'),
              'SINGBOX_TUN_ADAPTER_START_FAILED' => tr(
                'ساخت رابط مجازی TUN با خطا روبه‌رو شد.',
                'Virtual TUN interface could not start.'),
              'CISCO_ENGINE_UNAVAILABLE' => tr(
                'موتور سیسکو در بسته ویندوز آماده نیست.',
                'Bundled Cisco engine is not available.'),
              'CISCO_SERVER_PROFILE_MISSING' => tr(
                'اطلاعات اتصال سیسکو برای سرور انتخاب‌شده موجود نیست.',
                'Cisco credentials for this server are unavailable.'),
              'CISCO_PROFILE_MISSING_FIELDS' => tr(
                'آدرس یا اطلاعات ورود سیسکو ناقص است.',
                'Cisco endpoint or sign-in credentials are incomplete.'),
              'CISCO_NATIVE_START_FAILED' => tr(
                'موتور Cisco/OpenConnect نتوانست اجرا شود؛ وضعیت درایور و دسترسی مدیر را بررسی کنید.',
                'Cisco/OpenConnect could not start; check driver and Administrator access.'),
              'CISCO_PROCESS_EXITED' => tr(
                'موتور Cisco/OpenConnect قبل از تأیید اتصال بسته شد.',
                'Cisco/OpenConnect exited before the connection was verified.'),
              'CISCO_CERTIFICATE_UNTRUSTED' => tr(
                'گواهی TLS سرور سیسکو تأیید نشد؛ اتصال برای امنیت متوقف شد.',
                'Cisco server TLS certificate was not trusted; connection stopped safely.'),
              'CISCO_AUTHENTICATION_FAILED' => tr(
                'سرور سیسکو نام کاربری یا رمز عبور را نپذیرفت.',
                'Cisco server rejected the account credentials.'),
              'CISCO_ROUTE_SCRIPT_FAILED' => tr(
                'اسکریپت تنظیم شبکه OpenConnect در ویندوز خطا داد.',
                'OpenConnect Windows route/DNS script failed.'),
              'CISCO_TAP_ADAPTER_FAILED' => tr(
                'راه‌اندازی آداپتور مجازی OpenConnect در ویندوز ناموفق بود.',
                'OpenConnect virtual network adapter failed to initialize.'),
              'CISCO_POST_AUTH_TUNNEL_FAILED' => tr(
                'احراز هویت سیسکو انجام شد اما تونل یا تنظیم شبکه کامل نشد.',
                'Cisco authenticated, but tunnel or network setup did not complete.'),
              'CISCO_ENGINE_DEPENDENCY_FAILED' => tr(
                'موتور OpenConnect به علت مشکل DLL یا وابستگی ویندوز اجرا نشد.',
                'OpenConnect could not load a required Windows DLL or dependency.'),
              'CISCO_GATEWAY_UNREACHABLE' => tr(
                'ارتباط با درگاه سیسکو برقرار نشد.',
                'Cisco gateway could not be reached.'),
              'CISCO_EGRESS_NOT_VERIFIED' => tr(
                'اتصال سیسکو تأیید نشد؛ ترافیک اینترنت از تونل عبور نکرد.',
                'Cisco connection was not verified: internet traffic did not use the tunnel.'),
              'CISCO_GRACEFUL_DISCONNECT_FAILED' => tr(
                'قطع امن Cisco انجام نشد؛ تونل هنوز ممکن است فعال باشد.',
                'Cisco could not disconnect safely; the tunnel may still be active.'),
              'CISCO_ROUTE_RESTORE_UNVERIFIED' => tr(
                'سیسکو بسته شد ولی بازگشت مسیر اینترنت به حالت قبلی تأیید نشد.',
                'Cisco stopped but normal network routing was not verified.'),
              'CISCO_HEALTH_DEGRADED' => tr(
                'مسیر اینترنت سیسکو پاسخ تأییدشده ندارد.',
                'Cisco internet route is no longer verified.'),
              'CISCO_EGRESS_RECHECK_UNAVAILABLE' => tr(
                'موتور Cisco هنوز فعال است، اما بررسی مجدد IP اینترنت پاسخ نداد.',
                'Cisco is still running, but the public-IP recheck was unavailable.'),
              'CISCO_ROUTE_BYPASS_DETECTED' => tr(
                'IP اینترنت به مقدار قبل از اتصال برگشته؛ مسیر Cisco تأیید نشد.',
                'Public IP returned to its pre-VPN value; Cisco routing is unverified.'),
              'CISCO_NATIVE_STATUS_UNAVAILABLE' => tr(
                'وضعیت موتور Cisco از ویندوز دریافت نشد.',
                'Windows did not return the native Cisco process status.'),
              final code => tr(
                'خطای اتصال ${(_modernProtocol ?? _filter).toUpperCase()}: $code',
                '${(_modernProtocol ?? _filter).toUpperCase()} connection error: $code'),
            },
            style: const TextStyle(color: Colors.orangeAccent, fontSize: 11),
          ),
        ],
        const SizedBox(height: 16),
        glassCard(
          radius: 15,
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
          child: Row(children: [
            Expanded(child: Column(children: [
              txt(tr('مکان', 'Location'), size: 10, color: sub),
              const SizedBox(height: 4),
              Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min,
                children: [
                  if (selectedServer != null) CountryFlag(selectedServer!.flag, width: 24),
                  const SizedBox(width: 6),
                  Flexible(child: txt(selectedServer?.country ?? '—', size: 11, bold: true)),
                ]),
            ])),
            Expanded(child: Column(children: [
              txt(tr('آی‌پی عمومی', 'Public IP'), size: 10, color: sub),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: txt((_vpnVerified || _modernUp) ? (_publicIp ?? '—') : '—',
                    size: 12, bold: true),
              ),
            ])),
            Expanded(child: Column(children: [
              txt(tr('پروتکل', 'Protocol'), size: 10, color: sub),
              const SizedBox(height: 4),
              txt(_modernUp ? (VpnProtocols.byCode(_modernProtocol ?? '')?.name ?? 'sing-box') : _vpnUp ? 'WireGuard' : _filter == 'all'
                  ? tr('خودکار', 'Auto')
                  : (VpnProtocols.byCode(_filter)?.name ?? '—'),
                  size: 11, bold: true),
            ])),
          ]),
        ),
      ]),
    )));

    Widget heading(String name) => Row(children: [
      Expanded(child: txt(name, size: 24, bold: true)),
    ]);

    Widget serverRow(int index) {
      final server = demoServers[index];
      final nodeId = widget.servers!.servers[index].id;
      // Speed belongs to the currently connected tunnel only. Other nodes
      // cannot have truthful download/upload numbers without an active test.
      final activeHere = (_vpnUp && _activeNodeId == nodeId &&
              (_filter == 'wireguard' || _filter == 'all')) ||
          (_modernUp && _modernNodeId == nodeId &&
              _modernProtocol == _filter);
      return Padding(
        padding: const EdgeInsets.only(bottom: 9),
        child: glassCard(
          key: Key('devServer_$index'),
          selected: _selected == index,
          radius: 16,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
          onTap: () => _selectServerAndConnect(index),
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(children: [
              IconButton(
                tooltip: tr('علاقه‌مندی', 'Favorite'),
                onPressed: () => setState(() {
                  if (!_favorites.add(index)) _favorites.remove(index);
                }),
                icon: Icon(_favorites.contains(index)
                    ? Icons.star_rounded : Icons.star_border_rounded,
                    size: 20,
                    color: _favorites.contains(index)
                        ? const Color(0xFFFFC969) : sub),
              ),
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    CountryFlag(server.flag, width: 28),
                    const SizedBox(width: 9),
                    Expanded(child: txt('${server.country} · ${server.city}', bold: true)),
                  ]),
                  const SizedBox(height: 3),
                  txt(server.city, size: 10, color: sub),
                  if (activeHere) ...[
                    const SizedBox(height: 6),
                    Row(children: [
                      Icon(Icons.arrow_downward_rounded,
                        size: 12, color: const Color(0xFF6BB9BB)),
                      const SizedBox(width: 3),
                      Text(_rxBytesPerSecond == null
                          ? '—' : '${_formatTransferBytes(_rxBytesPerSecond!.round())}/s',
                        key: Key('activeServerDownload_$nodeId'),
                        style: TextStyle(fontSize: 10, color: sub)),
                      const SizedBox(width: 12),
                      Icon(Icons.arrow_upward_rounded,
                        size: 12, color: const Color(0xFF81AAB4)),
                      const SizedBox(width: 3),
                      Text(_txBytesPerSecond == null
                          ? '—' : '${_formatTransferBytes(_txBytesPerSecond!.round())}/s',
                        key: Key('activeServerUpload_$nodeId'),
                        style: TextStyle(fontSize: 10, color: sub)),
                    ]),
                  ],
                ],
              )),
              Tooltip(
                message: switch (_nodePingErrors[widget.servers!.servers[index].id]) {
                  'NO_PROBE_ADDRESS' => tr('پنل آدرس عمومی این سرور را ارائه نکرده است.',
                    'No public ping address was supplied for this server.'),
                  'ICMP_TIMEOUT_OR_BLOCKED' => tr('پینگ پاسخ نداد؛ ممکن است ICMP مسدود باشد.',
                    'No ping reply; ICMP may be blocked.'),
                  'PING_PROGRAM_UNAVAILABLE' => tr('دستور Ping ویندوز در دسترس نیست.',
                    'Windows Ping executable is unavailable.'),
                  'PING_FAILED' => tr('تست پینگ ناموفق بود.',
                    'Ping test failed.'),
                  'APPROXIMATE_RTT' => tr('زمان تقریبی شامل سربار اجرای Ping',
                    'Approximate timing including ping startup overhead'),
                  _ => tr('پینگ سرور', 'Server ping'),
                },
                child: Text(
                  _pingingNodes.contains(widget.servers!.servers[index].id)
                    ? '…'
                    : _nodePingErrors[widget.servers!.servers[index].id]
                        == 'NO_PROBE_ADDRESS' ? tr('بدون آدرس', 'No IP')
                    : ServerLatency.label(
                        _latencyFor(widget.servers!.servers[index]),
                        approximate: _nodePingErrors[
                          widget.servers!.servers[index].id] == 'APPROXIMATE_RTT'),
                  style: TextStyle(
                    fontSize: 11, fontWeight: FontWeight.w700,
                    color: ServerLatency.color(
                      _latencyFor(widget.servers!.servers[index])),
                  ),
                ),
              ),
              IconButton(
                key: Key('probeNode_${widget.servers!.servers[index].id}'),
                tooltip: tr('تست پینگ', 'Ping server'),
                onPressed: _pingingNodes.contains(widget.servers!.servers[index].id)
                    ? null : () => _probeNode(index),
                icon: Icon(Icons.bolt_rounded, size: 18, color: purple),
              ),
              const SizedBox(width: 8),
              Icon(((_vpnUp && _activeNodeId == widget.servers?.servers[index].id) || (_modernUp && _modernNodeId == widget.servers?.servers[index].id))
                ? Icons.verified_rounded : Icons.chevron_right_rounded,
                size: 19, color: ((_vpnUp && _activeNodeId == widget.servers?.servers[index].id) || (_modernUp && _modernNodeId == widget.servers?.servers[index].id))
                  ? const Color(0xFF33D6A6) : sub),
            ]),
          ),
        ),
          ),
        ),
      );
    }

    Widget xrayInboundRow(int index, XrayInboundProfile inbound) {
      final server = demoServers[index];
      final nodeId = widget.servers!.servers[index].id;
      final connected = _modernUp && _modernProtocol == 'v2ray' &&
          _modernNodeId == nodeId &&
          _selectedXrayInboundId == inbound.id;
      final label = switch (inbound.id) {
        'websocket_tls' => 'WS TLS',
        'xhttp_reality' => 'XHTTP Reality',
        'tcp_tls' => 'TCP TLS',
        _ => inbound.id,
      };
      return Padding(
        padding: const EdgeInsets.only(bottom: 9),
        child: glassCard(
          key: Key('xrayInbound_${nodeId}_${inbound.id}'),
          selected: connected ||
              (_filter == 'v2ray' && _explicitNodeId == nodeId &&
                  _explicitXrayInboundId == inbound.id),
          radius: 16,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: Key('connectXray_${nodeId}_${inbound.id}'),
              borderRadius: BorderRadius.circular(16),
              onTap: !Platform.isWindows || _vpnBusy ? null : () {
                setState(() {
                  _selected = index;
                  _explicitNodeId = nodeId;
                  _explicitXrayInboundId = inbound.id;
                  _selectedXrayNodeId = nodeId;
                  _selectedXrayInboundId = inbound.id;
                  _filter = 'v2ray';
                  _page = 'home';
                  _autoFastest = false;
                  _vpnError = null;
                });
                _persistManualConnectionChoice();
                _startXrayTunnel(nodeId, inboundId: inbound.id);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14, vertical: 13),
                child: Row(children: [
                  CountryFlag(server.flag, width: 28),
                  const SizedBox(width: 10),
                  Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      txt('${server.country} · $label', bold: true),
                      const SizedBox(height: 3),
                      txt('V2Ray / Xray', size: 10, color: sub),
                    ],
                  )),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: tr(
                      'زمان برقراری TCP با پورت اینباند، نه پینگ ICMP',
                      'TCP handshake to inbound port, not ICMP ping',
                    ),
                    child: Text(
                      _xrayInboundsProbing.contains(
                          XrayInboundLatency.key(inbound))
                          ? '…'
                          : _xrayInboundRtts.containsKey(
                              XrayInboundLatency.key(inbound)) &&
                              _xrayInboundRtts[XrayInboundLatency.key(inbound)] == null
                              ? tr('بدون پاسخ', 'No reply')
                              : ServerLatency.label(
                                  _xrayInboundRtts[XrayInboundLatency.key(inbound)]),
                      key: Key('xrayRtt_${nodeId}_${inbound.id}'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: ServerLatency.color(
                            _xrayInboundRtts[XrayInboundLatency.key(inbound)]),
                      ),
                    ),
                  ),
                  IconButton(
                    key: Key('probeXray_${nodeId}_${inbound.id}'),
                    tooltip: tr('تست پورت اینباند', 'Probe inbound TCP port'),
                    onPressed: _xrayInboundsProbing.contains(
                            XrayInboundLatency.key(inbound))
                        ? null : () => _probeXrayInbound(inbound),
                    icon: Icon(Icons.bolt_rounded,
                        color: purple, size: 18),
                  ),
                  const SizedBox(width: 4),
                  Icon(connected ? Icons.verified_rounded :
                    Icons.power_settings_new_rounded,
                    size: 20,
                    color: connected ? const Color(0xFF33D6A6) : purple),
                ]),
              ),
            ),
          ),
        ),
      );
    }

    // All 16 chips remain visible. Admin-selected protocols will replace
    // the preview's complete catalog after an authenticated panel session.
    Widget fastestServerControl() => Container(
      key: const Key('liveAutoFastestServer'),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: purple.withValues(alpha: _dark ? .12 : .06),
        border: Border.all(color: purple.withValues(alpha: .32)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.auto_awesome_rounded, color: purple, size: 17),
        const SizedBox(width: 6),
        Text(tr('سریع‌ترین سرور', 'Fastest server'),
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700,
            color: ink)),
        const SizedBox(width: 4),
        if (_fastestConnecting)
          const SizedBox(width: 19, height: 19,
            child: CircularProgressIndicator(strokeWidth: 2))
        else Switch(
          key: const Key('autoFastestServerToggle'),
          value: _autoFastest,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          // Allow turning automatic selection OFF while connected; never
          // start a replacement tunnel in the middle of an active session.
          onChanged: !Platform.isWindows || _vpnBusy || _fastestConnecting ||
                  ((_modernUp || _vpnUp) && !_autoFastest)
              ? null : (enabled) {
            if (enabled) {
              _enableFastestAndConnect();
            } else {
              setState(() => _autoFastest = false);
            }
          },
        ),
      ]),
    );

    Widget filters() => Container(
      key: const Key('devProtocolFilters'),
      width: double.infinity,
      alignment: AlignmentDirectional.centerStart,
      child: Wrap(
        alignment: WrapAlignment.start,
        runSpacing: 8,
        spacing: 7,
        children: [
          for (final entry in <(String, String)>[
            ('all', tr('همه', 'All')),
            for (final p in VpnProtocols.all)
              if (_protocolInPlan(p.code)) (p.code, p.name),
          ])
            ChoiceChip(
              key: Key('devFilter_${entry.$1}'),
              label: txt(entry.$2, size: 11,
                color: _filter == entry.$1 ? Colors.white : ink),
              selected: _filter == entry.$1,
              showCheckmark: false,
              selectedColor: _dark
                  ? const Color(0xFF537E96) : const Color(0xFF648CA2),
              backgroundColor: panel,
              side: BorderSide(color: _filter == entry.$1 ? purple : line),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)),
              onSelected: entry.$1 != 'all' &&
                      !_protocolEntitled(entry.$1)
                  ? null : (_) {
                setState(() {
                  // A protocol chip is an explicit manual choice.
                  _filter = entry.$1;
                  if (_filter != 'v2ray') _explicitXrayInboundId = null;
                  _autoFastest = false;
                });
                _persistManualConnectionChoice();
                if (entry.$1 == 'v2ray') _loadXrayGroups();
                if (_isVitoryPlan &&
                    (entry.$1 == 'hysteria2' || entry.$1 == 'all')) {
                  unawaited(_loadVitoryHysteriaNodes());
                  if (_xrayAuthorized) {
                    unawaited(_loadXrayGroups());
                  }
                }
                if (entry.$1 == 'socks5') {
                  unawaited(_refreshSocks5AvailableNodes());
                }
              },
            ),
        ],
      ),
    );

    Widget locations() {
      final query = _search.trim().toLowerCase();
      // A previously saved protocol can become unavailable when the owner
      // changes the plan. Preserve the choice, but never show/connect nodes
      // under a protocol this account is no longer entitled to use.
      final allowedFilter = _filter == 'all' ||
          _protocolEntitled(_filter);
      final matching = <int>[
        for (int i = 0; i < demoServers.length; i++)
          if (allowedFilter &&
              _vitoryNodeHasProfile(widget.servers!.servers[i].id) &&
              (_filter != 'socks5' ||
              _socks5AssignedNodeIds == null ||
              _socks5AssignedNodeIds!.contains(widget.servers!.servers[i].id)) &&
              (query.isEmpty ||
              ('${demoServers[i].country} ${demoServers[i].city} '
               '${_countryLabel(demoServers[i].flag)}')
                .toLowerCase().contains(query)))
            i,
      ];
      final grouped = <String, List<int>>{};
      for (final i in matching) {
        final country = CountryFlag.normalizedCode(demoServers[i].flag);
        grouped.putIfAbsent(country, () => <int>[]).add(i);
      }
      Widget countryGroup(String country, List<int> indices) {
        final inboundCount = _filter == 'v2ray'
            ? indices.fold<int>(0, (total, i) => total +
                _inboundsForNode(widget.servers!.servers[i].id).length)
            : indices.length;
        final opened = query.isNotEmpty || _expandedCountries.contains(country);
        final connectedInGroup = indices.any((i) {
          final id = widget.servers?.servers[i].id;
          return (_vpnUp && _activeNodeId == id) ||
              (_modernUp && _modernNodeId == id);
        });
        return Padding(
          key: Key('countryGroup_$country'),
          padding: const EdgeInsets.only(bottom: 10),
          child: glassCard(
            radius: 17,
            child: Column(children: [
              Material(
                color: Colors.transparent,
                child: InkWell(
                  key: Key('countryToggle_$country'),
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => setState(() {
                    if (!_expandedCountries.add(country)) {
                      _expandedCountries.remove(country);
                    }
                  }),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 15, vertical: 15),
                    child: Row(children: [
                      CountryFlag(country, width: 30),
                      const SizedBox(width: 12),
                      Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          txt(_countryLabel(country), bold: true, size: 14),
                          const SizedBox(height: 3),
                          txt(tr('$inboundCount سرور', '$inboundCount servers'),
                              size: 11, color: sub),
                        ],
                      )),
                      if (connectedInGroup)
                        Icon(Icons.verified_rounded,
                            color: const Color(0xFF32D5A5), size: 20),
                      const SizedBox(width: 10),
                      AnimatedRotation(
                        turns: opened ? .5 : 0,
                        duration: const Duration(milliseconds: 230),
                        child: Icon(Icons.keyboard_arrow_down_rounded,
                            color: sub, size: 25),
                      ),
                    ]),
                  ),
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeInOutCubic,
                alignment: Alignment.topCenter,
                child: opened
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(9, 0, 9, 7),
                        child: Column(children: [
                          Divider(color: line),
                          for (final i in indices)
                            if (_filter == 'v2ray') ...[
                              for (final inbound in _inboundsForNode(
                                  widget.servers!.servers[i].id))
                                xrayInboundRow(i, inbound),
                              if (!_xrayGroupsLoading && _xrayGroupsLoaded &&
                                  _inboundsForNode(
                                      widget.servers!.servers[i].id).isEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 10),
                                  child: txt(tr(
                                    'اینباند معتبر Xray برای این سرور و اشتراک دریافت نشد.',
                                    'No valid Xray inbound was delivered for this account and node.'),
                                    size: 11, color: const Color(0xFFFFBE67)),
                                ),
                            ] else
                              serverRow(i),
                        ]),
                      )
                    : const SizedBox(width: double.infinity),
              ),
            ]),
          ),
        );
      }
      return glassCard(
        key: const Key('devLocationListingCard'),
        radius: 23,
        padding: const EdgeInsets.all(16),
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          heading(tr('مکان‌ها', 'Locations')),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: SizedBox(height: 46, child: TextField(
              key: const Key('devProtocolSearch'),
              onChanged: (value) => setState(() => _search = value),
              decoration: InputDecoration(
                isDense: true,
                hintText: tr('جستجوی سرور', 'Search servers'),
                prefixIcon: const Icon(Icons.search_rounded),
                filled: true,
                fillColor: panel,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(13)),
              ),
            ))),
            const SizedBox(width: 6),
            IconButton(
              key: const Key('devRefreshServers'),
              tooltip: tr('به‌روزرسانی', 'Refresh'),
              onPressed: () {
                widget.onRefresh();
                if (_filter == 'v2ray') _loadXrayGroups(refresh: true);
                _probeAllNodes();
              },
              icon: const Icon(Icons.refresh_rounded),
            ),
          ]),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _pingAllBusy ? null : () {
              _probeAllNodes();
              if (_filter == 'v2ray') _probeAllXrayInbounds();
            },
            icon: const Icon(Icons.bolt_rounded),
            label: Text(tr('تست پینگ همه سرورها', 'Ping all servers')),
          ),
          const SizedBox(height: 13),
          filters(),
          const SizedBox(height: 10),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: fastestServerControl(),
          ),
          const SizedBox(height: 12),
          if (_filter == 'socks5' && _socks5NodesLoading)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (_filter == 'socks5' && _socks5NodesError != null)
            Padding(
              padding: const EdgeInsets.all(9),
              child: TextButton.icon(
                onPressed: _refreshSocks5AvailableNodes,
                icon: const Icon(Icons.refresh_rounded),
                label: Text(tr('دریافت سرورهای مجاز SOCKS5',
                               'Retry authorized SOCKS5 nodes')),
              ),
            ),
          if (_isVitoryPlan && _vitoryHysteriaLoading &&
              (_filter == 'all' || _filter == 'hysteria2'))
            const Padding(
              padding: EdgeInsets.all(12),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (_isVitoryPlan && _vitoryHysteriaError != null &&
              (_filter == 'all' || _filter == 'hysteria2'))
            TextButton.icon(
              onPressed: () => _loadVitoryHysteriaNodes(refresh: true),
              icon: const Icon(Icons.refresh_rounded),
              label: Text(tr(
                'دریافت دوباره سرورهای هیستریا',
                'Retry loading Hysteria servers')),
            ),
          if (_filter == 'v2ray' && _xrayGroupsLoading)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (_filter == 'v2ray' && _xrayGroupsError != null)
            TextButton.icon(
              onPressed: () => _loadXrayGroups(refresh: true),
              icon: const Icon(Icons.refresh_rounded),
              label: Text(tr('دریافت دوباره اینباندها', 'Retry loading inbounds')),
            ),
          for (final country in grouped.keys)
            countryGroup(country, grouped[country]!),
          if (widget.serverRefreshError != null)
            Padding(
              padding: const EdgeInsets.all(18),
              child: Column(children: [
                txt(switch (widget.serverRefreshError) {
                  'APP_SESSION_EXPIRED' => tr(
                    'نشست ورود منقضی شده است. دوباره وارد حساب شوید.',
                    'Session expired. Sign in again.'),
                  'APP_NOT_AUTHORIZED' => tr(
                    'دسترسی این حساب در پنل مجاز نیست.',
                    'This account is not authorized on the panel.'),
                  'APP_PANEL_ENDPOINT_MISSING' => tr(
                    'مسیر دریافت سرورها در نسخه فعلی پنل وجود ندارد.',
                    'The panel does not provide the required server endpoint.'),
                  'APP_SERVER_SCHEMA_INVALID' => tr(
                    'اطلاعات سرورهای پنل ناقص یا نامعتبر است.',
                    'Panel server inventory is malformed.'),
                  'APP_PROTOCOL_SCHEMA_INVALID' => tr(
                    'فهرست پروتکل‌های پلن از پنل نامعتبر دریافت شد.',
                    'The panel returned an invalid plan protocol catalog.'),
                  'APP_PANEL_TLS_FAILURE' => tr(
                    'اتصال امن TLS به پنل ناموفق بود.',
                    'Secure TLS connection to the panel failed.'),
                  'APP_PANEL_NETWORK_UNAVAILABLE' => tr(
                    'ارتباط شبکه با پنل برقرار نشد.',
                    'Could not reach the panel over the network.'),
                  'APP_PANEL_TIMEOUT' => tr(
                    'دریافت اطلاعات پنل بیش از حد طول کشید.',
                    'Panel request timed out.'),
                  'APP_PANEL_RATE_LIMITED' => tr(
                    'تعداد درخواست‌ها زیاد است. کمی بعد دوباره تلاش کنید.',
                    'Too many requests. Retry later.'),
                  'APP_PANEL_SERVER_ERROR' => tr(
                    'سرور پنل هنگام دریافت اطلاعات خطا داد.',
                    'Panel server returned an error.'),
                  _ => tr(
                    'دریافت فهرست سرورها ناموفق بود. دوباره تلاش کنید.',
                    'Server refresh failed. Please retry.'),
                }, align: TextAlign.center,
                  color: const Color(0xFFFFBE67)),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: widget.onRefresh,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(tr('تلاش دوباره', 'Retry')),
                ),
              ]),
            )
          else if (matching.isEmpty)
            Padding(
              padding: const EdgeInsets.all(22),
              child: txt(!allowedFilter
                ? tr('این پروتکل در دسته‌بندی فعلی اشتراک مجاز نیست.',
                     'This protocol is not available in your plan category.')
                : widget.servers == null
                ? tr('در حال دریافت سرورها...', 'Loading servers...')
                : _isVitoryPlan
                ? tr('هیچ سروری با پروفایل معتبر این پروتکل برای اشتراک شما دریافت نشده است.',
                     'No server with a valid profile for this protocol was delivered to your account.')
                : tr('سروری پیدا نشد', 'No servers found'),
                align: TextAlign.center, color: sub),
            ),
        ],
        ),
      );
    }

    Widget metric(IconData icon, String title, String value,
        {String? detail}) => glassCard(
      radius: 17,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(icon, color: purple, size: 18),
            const SizedBox(width: 8),
            Expanded(child: txt(title, size: 11, color: sub)),
          ]),
          const SizedBox(height: 16),
          txt(value, size: 18, bold: true),
          if (detail != null) ...[
            const SizedBox(height: 4),
            txt(detail, size: 10, color: sub),
          ],
        ],
      ),
    );

    Widget trafficCard(IconData icon, String label,
        double? bytesPerSecond, List<double> history, String total,
        Color color) => glassCard(
      radius: 19,
      padding: const EdgeInsets.fromLTRB(12, 13, 12, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                color: color.withValues(alpha: .13)),
              child: Icon(icon, color: color, size: 19)),
            const SizedBox(width: 7),
            Expanded(child: Text(label, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: ink, fontSize: 12,
                fontWeight: FontWeight.w700))),
          ]),
          const SizedBox(height: 10),
          Text(bytesPerSecond == null ? '—'
              : _formatTransferBytes(bytesPerSecond.round()) + '/s',
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: ink, fontSize: 19,
              fontWeight: FontWeight.w800)),
          const SizedBox(height: 9),
          TunnelTrafficChart(samples: history,
            color: color, dark: _dark, height: 49),
          const SizedBox(height: 7),
          Text(tr('کل این اتصال: ', 'Session total: ') + total,
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: sub, fontSize: 10)),
        ],
      ),
    );

    Widget connectionStats() => glassCard(
      key: const Key('devConnectionStats'),
      radius: 23,
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(child: txt(tr('وضعیت شبکه', 'Network status'),
              size: 17, bold: true)),
            smallPill(
                Platform.isMacOS && _macOsTunnelState == 'os_connected_unverified'
                  ? tr('اتصال سیستم‌عامل؛ ترافیک تأیید نشده',
                      'OS connected; traffic unverified')
                : Platform.isMacOS &&
                    const {'connecting', 'reasserting'}.contains(_macOsTunnelState)
                  ? tr('در حال اتصال در macOS', 'macOS connecting')
                : Platform.isMacOS && _macOsTunnelState == 'status_unavailable'
                  ? tr('وضعیت نامشخص', 'Status unavailable')
                : Platform.isMacOS && _macOsTunnelState == 'disconnecting'
                  ? tr('در حال قطع اتصال', 'Disconnecting')
                : _modernUp ? tr('تونل فعال', 'Tunnel active') :
                _vpnVerified ? tr('دست‌دهی تأیید شد', 'Handshake verified') :
                _vpnUp ? tr('رابط فعال', 'Interface active') :
                tr('قطع', 'Disconnected')),
          ]),
          const SizedBox(height: 11),
          Row(children: [
            ValueListenableBuilder<int>(
          valueListenable: _connectedSeconds,
          builder: (context, elapsed, child) => AnimatedOpacity(
            duration: const Duration(milliseconds: 260),
            opacity: _verifiedConnectionActive ? 1 : .68,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.timer_outlined, size: 17,
                    color: _verifiedConnectionActive
                        ? const Color(0xFF36E5BB) : sub),
                const SizedBox(width: 7),
                txt(tr('مدت اتصال', 'Connected for'),
                    size: 12, color: sub),
                const SizedBox(width: 8),
                Text(_formatConnectedSeconds(elapsed),
                    key: const Key('liveConnectionDuration'),
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: _verifiedConnectionActive
                          ? const Color(0xFF36E5BB) : sub,
                    )),
              ],
            ),
          ),
        ),
            const Spacer(),
            IconButton(
              key: const Key('liveRefreshTunnelStatus'),
              tooltip: tr('به‌روزرسانی اتصال', 'Refresh connection status'),
              onPressed: _vpnBusy ? null : _refreshVpnStatus,
              icon: Icon(Icons.refresh_rounded, color: purple, size: 19),
            ),
          ]),
          const SizedBox(height: 23),
          Row(children: [
            Expanded(child: glassCard(
              radius: 17,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Container(
                      key: const Key('livePingLightningIcon'),
                      height: 29, width: 29,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: [
                          ServerLatency.color(_connectedServerRtt)
                            .withValues(alpha: .20),
                          purple.withValues(alpha: .12),
                        ]),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: ServerLatency.color(_connectedServerRtt)
                            .withValues(alpha: .36)),
                      ),
                      child: Icon(Icons.bolt_rounded,
                        color: ServerLatency.color(_connectedServerRtt),
                        size: 20),
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: txt(tr('پینگ سرور', 'Server ping'),
                        size: 11, color: sub)),
                  ]),
                  const SizedBox(height: 16),
                  Text(ServerLatency.label(_connectedServerRtt,
                      approximate: _connectedServerPingApproximate),
                    style: TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold,
                      color: ServerLatency.color(_connectedServerRtt))),
                  const SizedBox(height: 5),
                  Text(_vpnVerified && _httpsLatencyMs != null
                    ? 'HTTPS: $_httpsLatencyMs ms'
                    : _modernUp && _modernProtocol == 'v2ray' &&
                          _connectedServerRtt != null
                          ? tr('زمان برقراری TCP اینباند', 'Inbound TCP handshake time')
                          : tr('زمان پاسخ ICMP', 'ICMP round-trip time'),
                    style: TextStyle(fontSize: 10, color: sub)),
                  if (_modernUp && _modernProtocol == 'cisco') ...[
                    const SizedBox(height: 5),
                    Text(
                      switch (_ciscoTransportMode) {
                        'dtls_log_established' => tr(
                            'DTLS/UDP برقرار (گزارش موتور)',
                            'DTLS/UDP established (engine log)'),
                        'dtls_log_failed' => tr(
                            'DTLS/UDP ناموفق؛ احتمال استفاده از TCP',
                            'DTLS/UDP failed; TCP fallback possible'),
                        _ => tr('DTLS/UDP تأیید نشده', 'DTLS/UDP unverified'),
                      },
                      style: TextStyle(fontSize: 10,
                          color: _ciscoTransportMode == 'dtls_log_failed'
                              ? const Color(0xFFFFB878) : sub)),
                  ],
                ],
              ),
            )),
            const SizedBox(width: 10),
            Expanded(child: metric(Icons.public_rounded,
              tr('آی‌پی عمومی', 'Public IP'),
              (_vpnVerified || _modernUp) ? (_publicIp ?? '—') : '—')),
          ]),
          const SizedBox(height: 18),
          Row(children: [
            Expanded(child: trafficCard(
              Icons.arrow_downward_rounded,
              tr('دانلود', 'Download'),
              _rxBytesPerSecond, _rxHistory,
              _modernUp
                  ? (_modernRx == null ? '—'
                      : _formatTransferBytes(_modernRx!))
                  : _vpnUp ? _formatTransferBytes(_vpnRx) : '—',
              const Color(0xFF6BB9BB))),
            const SizedBox(width: 10),
            Expanded(child: trafficCard(
              Icons.arrow_upward_rounded,
              tr('آپلود', 'Upload'),
              _txBytesPerSecond, _txHistory,
              _modernUp
                  ? (_modernTx == null ? '—'
                      : _formatTransferBytes(_modernTx!))
                  : _vpnUp ? _formatTransferBytes(_vpnTx) : '—',
              const Color(0xFF81AAB4))),
          ]),
          const SizedBox(height: 25),
          glassCard(
            radius: 14,
            padding: EdgeInsets.zero,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: const Key('liveOpenLocationsFromNetwork'),
                borderRadius: BorderRadius.circular(14),
                onTap: () => setState(() => _page = 'locations'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 11),
                  child: Row(children: [
                    if (selectedServer != null)
                      CountryFlag(selectedServer!.flag, width: 30),
                    const SizedBox(width: 9),
                    Expanded(child: txt(
                      selectedServer?.country ?? '—', bold: true)),
                    Text(tr('مکان‌ها', 'Locations'),
                      style: TextStyle(
                        color: purple, fontSize: 12,
                        fontWeight: FontWeight.w700)),
                    const SizedBox(width: 5),
                    Icon(Icons.chevron_right_rounded,
                      color: purple, size: 19),
                  ]),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    // Main connection page: compact, real subscription lifecycle details.
    // The account page still owns the full breakdown and edit/refresh actions.
    // A missing snapshot displays dashes, never fictitious quota/dates.
    Widget reservedRenewalNotice(ReservedRenewalSnapshot renewal,
        {required bool compact}) {
      final accent = renewal.needsReview
          ? const Color(0xFFFFB878) : purple;
      final description = renewal.needsReview
          ? tr('تمدید نیازمند بررسی است؛ اعتبار دوره بعد مصرف نشده است.',
               'Renewal needs review; the next period has not been used.')
          : tr('با پایان حجم یا تاریخ فعلی، دوره بعد خودکار فعال می‌شود.',
               'The next period activates after current quota or expiry ends.');
      return Container(
        key: Key(compact ? 'liveHomeReservedRenewal' : 'accountReservedRenewal'),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: _dark ? .12 : .06),
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: accent.withValues(alpha: .32)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Icon(renewal.needsReview ? Icons.info_outline_rounded
                  : Icons.event_repeat_rounded, color: accent, size: 18),
              const SizedBox(width: 7),
              Expanded(child: Text(
                renewal.needsReview
                    ? tr('تمدید نیازمند بررسی', 'Renewal needs review')
                    : tr('تمدید رزرو شده', 'Reserved renewal'),
                style: TextStyle(color: ink, fontWeight: FontWeight.w800,
                    fontSize: compact ? 11 : 14))),
            ]),
            const SizedBox(height: 7),
            Text(renewal.planName,
                maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: ink, fontWeight: FontWeight.w700,
                    fontSize: compact ? 11 : 13)),
            const SizedBox(height: 4),
            Text(
              '${_formatBytes(renewal.trafficBytes)} · ${renewal.durationDays} '
              + tr('روز', 'days'),
              style: TextStyle(color: ink, fontWeight: FontWeight.w600,
                  fontSize: compact ? 10 : 12)),
            const SizedBox(height: 6),
            Text(description, style: TextStyle(color: sub,
                fontSize: compact ? 10 : 12)),
            if (!compact) ...[
              const SizedBox(height: 6),
              Text(tr('ثبت تمدید: ', 'Reserved on: ')
                  + renewal.reservedAt.toLocal().toIso8601String().split('T').first,
                style: TextStyle(color: sub, fontSize: 11)),
            ],
          ]),
      );
    }

    Widget homeSubscriptionSummary() {
      final account = widget.account;
      final used = account?.trafficUsedBytes ?? 0;
      final limit = account?.trafficLimitBytes ?? 0;
      final unlimited = account != null && limit <= 0;
      final fraction = account == null || limit <= 0
          ? 0.0 : (used / limit).clamp(0.0, 1.0);
      final expires = account?.expiresAt;
      final days = expires?.difference(DateTime.now()).inDays;
      final total = account == null ? '—'
          : unlimited ? tr('نامحدود', 'Unlimited') : _formatBytes(limit);
      final remaining = account == null ? '—'
          : unlimited ? tr('نامحدود', 'Unlimited')
          : _formatBytes((limit - used).clamp(0, limit).toInt());
      final daysLabel = account == null ? '—'
          : expires == null
              ? (account.activationDurationDays != null &&
                  account.activationDurationDays! > 0
                    ? tr('پس از اولین اتصال', 'After first connection')
                    : tr('نامحدود', 'Unlimited'))
              : days == null ? '—' : days < 0
                  ? tr('منقضی', 'Expired')
                  : tr('${days + 1} روز', '${days + 1} days');
      const cyan = Color(0xFF6BB9BB);
      const violet = Color(0xFF81AAB4);

      Widget miniMetric(Key key, IconData icon, String label, String value,
          Color accent) => Container(
        key: key,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: _dark ? .09 : .055),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: accent.withValues(alpha: .25)),
        ),
        child: Row(children: [
          Icon(icon, color: accent, size: 19),
          const SizedBox(width: 8),
          Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10, color: sub)),
              const SizedBox(height: 4),
              Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: ink,
                    fontWeight: FontWeight.w800)),
            ],
          )),
        ]),
      );

      Widget usageMini() => Container(
        key: const Key('liveHomeUsageCompact'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(13),
          gradient: LinearGradient(colors: [
            purple.withValues(alpha: _dark ? .19 : .08),
            cyan.withValues(alpha: _dark ? .075 : .03),
          ]),
          border: Border.all(color: purple.withValues(alpha: .28)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              Icon(Icons.data_usage_rounded, size: 17, color: purple),
              const SizedBox(width: 7),
              Expanded(child: Text(tr('حجم مصرفی', 'Data usage'),
                style: TextStyle(fontSize: 10, color: sub))),
              Text(account == null ? '—' : _formatBytes(used),
                style: TextStyle(color: ink, fontSize: 14,
                  fontWeight: FontWeight.w800)),
              Text(' / $total',
                style: TextStyle(fontSize: 10, color: sub)),
            ]),
            const SizedBox(height: 9),
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: LinearProgressIndicator(
                key: const Key('liveHomeDataProgress'),
                minHeight: 5, value: fraction,
                backgroundColor: purple.withValues(alpha: .17),
                color: fraction >= .9
                    ? const Color(0xFFFFB26B) : purple),
            ),
            const SizedBox(height: 5),
            Text(tr('باقی‌مانده: ', 'Remaining: ') + remaining,
              style: const TextStyle(color: cyan, fontSize: 10),
              maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
      );

      return glassCard(
        key: const Key('liveHomeSubscriptionSummary'),
        radius: 20,
        padding: const EdgeInsets.fromLTRB(12, 9, 12, 11),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              Icon(Icons.verified_user_outlined, color: purple, size: 17),
              const SizedBox(width: 7),
              Expanded(child: txt(tr('اعتبار اشتراک', 'Subscription details'),
                size: 12, bold: true)),
              if (account != null)
                Text(unlimited ? tr('نامحدود', 'Unlimited')
                    : tr('حجمی', 'Metered'),
                  style: const TextStyle(color: cyan, fontSize: 10)),
              IconButton(
                key: const Key('liveHomeRefreshAccount'),
                tooltip: tr('به‌روزرسانی اشتراک', 'Refresh subscription'),
                onPressed: widget.onRefreshAccount,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(
                    minWidth: 31, minHeight: 29),
                icon: Icon(Icons.refresh_rounded, color: purple, size: 17)),
            ]),
            const SizedBox(height: 5),
            // Compact in-panel account details immediately beneath Connect.
            // Compact account summary sits within the connection panel.
            usageMini(),
            const SizedBox(height: 7),
            Row(children: [
              Expanded(child: miniMetric(
                const Key('liveHomeExpiryChip'),
                Icons.calendar_month_outlined,
                tr('تاریخ انقضا', 'Expiry date'),
                _expiryLabel(), violet)),
              const SizedBox(width: 7),
              Expanded(child: miniMetric(
                const Key('liveHomeTimeChip'),
                Icons.hourglass_bottom_rounded,
                tr('زمان باقی‌مانده', 'Time remaining'),
                daysLabel, cyan)),
            ]),
            if (account?.reservedRenewal != null) ...[
              const SizedBox(height: 8),
              reservedRenewalNotice(account!.reservedRenewal!, compact: true),
            ],
            if (widget.accountError != null) ...[
              const SizedBox(height: 6),
              Text(tr('اطلاعات حساب در دسترس نیست؛ تازه‌سازی کنید.',
                  'Account info unavailable; please refresh.'),
                style: const TextStyle(
                  fontSize: 10, color: Color(0xFFFFB878))),
            ],
          ],
        ),
      );
    }

    Widget home() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading(tr('اتصال سریع', 'Quick connect')),
        const SizedBox(height: 16),
        LayoutBuilder(builder: (context, constraints) {
          final split = constraints.maxWidth >= 740;
          if (!split) {
            return Column(children: [
              powerCard(subscriptionContent: homeSubscriptionSummary()),
              const SizedBox(height: 12),
              connectionStats(),
            ]);
          }
          return Directionality(
            textDirection: _rtl ? TextDirection.rtl : TextDirection.ltr,
            child: IntrinsicHeight(
              key: const Key('liveBalancedConnectionPanels'),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 5, child: Directionality(
                    textDirection: _rtl ? TextDirection.rtl : TextDirection.ltr,
                    child: powerCard(
                      subscriptionContent: homeSubscriptionSummary()),
                  )),
                  const SizedBox(width: 14),
                  Expanded(flex: 5, child: Directionality(
                    textDirection: _rtl ? TextDirection.rtl : TextDirection.ltr,
                    child: connectionStats(),
                  )),
                ],
              ),
            ),
          );
        }),

      ],
    );

    Widget settingLine(IconData icon, String title,
        {bool disabled = false, VoidCallback? onTap}) => Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: glassCard(
        radius: 16,
        padding: EdgeInsets.zero,
        child: Material(
          color: Colors.transparent,
          child: ListTile(
            dense: true,
            visualDensity: const VisualDensity(vertical: -2),
            contentPadding: const EdgeInsets.symmetric(horizontal: 13),
            leading: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: purple.withValues(alpha: .16),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, color: purple, size: 19),
            ),
            title: txt(title, bold: true, size: 12),
            trailing: disabled
                ? Icon(Icons.lock_outline_rounded, color: sub, size: 17)
                : Icon(Icons.arrow_forward_ios_rounded, color: sub, size: 15),
            onTap: disabled ? null : onTap,
          ),
        ),
      ),
    );

    Widget settingsSectionTitle(String title, IconData icon) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 9, 4, 10),
      child: Row(children: [
        Icon(icon, color: purple, size: 18),
        const SizedBox(width: 9),
        Expanded(child: txt(title, bold: true, size: 14)),
      ]),
    );

    Widget settings() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading(tr('تنظیمات', 'Settings')),
        const SizedBox(height: 17),
        if (Platform.isIOS)
          glassCard(
            padding: const EdgeInsets.all(18),
            child: Row(children: [
              Icon(Icons.shield_outlined, color: purple),
              const SizedBox(width: 12),
              Expanded(child: txt(tr(
                'تنظیمات موتور VPN پس از تکمیل Network Extension فعال می‌شوند.',
                'VPN engine settings will be available after Network Extension integration.'),
                size: 12)),
            ]),
          )
        else
          VpnSettingsScreen(
            key: const Key('inlineVpnSettings'),
            tenant: widget.panel.namespace,
            account: widget.username,
            embedded: true,
          ),
        const SizedBox(height: 16),
        settingsSectionTitle(tr('برنامه', 'Application'),
            Icons.tune_rounded),
        settingLine(
          Icons.language_rounded,
          tr('زبان برنامه', 'App language'),
          onTap: _changeLanguage,
        ),
        settingLine(
          Icons.refresh_rounded,
          tr('به‌روزرسانی سرورها و حساب', 'Refresh servers & account'),
          onTap: () {
            widget.onRefreshAccount();
            widget.onRefresh();
            _probeAllNodes();
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(tr('به‌روزرسانی شروع شد.',
                  'Refreshing account and servers.')),
            ));
          },
        ),
        if (widget.onBrandRefresh != null)
          settingLine(
            Icons.palette_outlined,
            tr('همگام‌سازی ظاهر', 'Sync appearance'),
            onTap: () async {
              final success = await widget.onBrandRefresh!.call();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(success
                    ? tr('ظاهر از پنل دریافت شد.', 'Appearance synchronized.')
                    : tr('همگام‌سازی ناموفق بود.',
                        'Could not synchronize appearance.')),
              ));
            },
          ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          key: const Key('settingsSignOut'),
          onPressed: _vpnBusy ? null : _disconnectAndSignOut,
          icon: const Icon(Icons.logout_rounded),
          label: Text(tr('خروج از حساب', 'Sign out')),
        ),
        if (_vpnUp || _vpnCleanup || _vpnBusy)
          Padding(
            padding: const EdgeInsets.only(top: 7),
            child: Text(tr('خروج، ابتدا اتصال VPN را قطع می‌کند.',
                'Signing out will disconnect the VPN first.'),
                style: TextStyle(color: sub, fontSize: 11)),
          ),
      ],
    );


    Widget account() {
      final current = widget.account;
      final limit = current?.trafficLimitBytes ?? 0;
      final used = current?.trafficUsedBytes ?? 0;
      final hasLimit = current != null && limit > 0;
      final fraction = hasLimit ? (used / limit).clamp(0.0, 1.0) : 0.0;
      final daysLeft = current?.expiresAt?.difference(DateTime.now()).inDays;
      final expiryText = _expiryLabel();
      final deviceText = widget.plan == null ? '—' :
          widget.plan!.deviceLimit == 0 ? tr('نامحدود', 'Unlimited')
          : '${widget.plan!.deviceLimit}';
      final active = current?.status.toLowerCase() == 'active';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(child: heading(tr('حساب من', 'My account'))),
            IconButton(
              tooltip: tr('به‌روزرسانی حساب', 'Refresh account'),
              onPressed: widget.onRefreshAccount,
              icon: Icon(Icons.refresh_rounded, color: purple),
            ),
          ]),
          const SizedBox(height: 16),
          glassCard(
            key: const Key('accountIdentityCard'),
            radius: 25,
            padding: const EdgeInsets.all(23),
            child: Row(children: [
              Container(
                height: 64, width: 64,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(19),
                  gradient: const LinearGradient(
                    colors: [Color(0xFF789EB2), Color(0xFF49778C)],
                  ),
                ),
                child: const Icon(Icons.shield_outlined,
                    color: Colors.white, size: 33),
              ),
              const SizedBox(width: 16),
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(widget.username, maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: ink,
                      fontSize: 16, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 9),
                  Row(children: [
                    Icon(active ? Icons.verified_rounded : Icons.info_outline,
                        size: 16, color: active
                            ? const Color(0xFF31D3B4) : purple),
                    const SizedBox(width: 5),
                    Flexible(child: txt(current == null
                        ? tr('دریافت اطلاعات حساب', 'Loading account details')
                        : active ? tr('اشتراک فعال', 'Active subscription')
                        : current.status,
                        size: 12, color: sub)),
                  ]),
                ],
              )),
            ]),
          ),
          const SizedBox(height: 15),
          if (current?.reservedRenewal != null) ...[
            reservedRenewalNotice(current!.reservedRenewal!, compact: false),
            const SizedBox(height: 15),
          ],
          glassCard(
            key: const Key('accountTrafficCard'),
            radius: 24,
            padding: const EdgeInsets.all(23),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: purple.withValues(alpha: .17),
                      borderRadius: BorderRadius.circular(13)),
                    child: Icon(Icons.data_usage_rounded, color: purple),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: txt(tr('حجم مصرف‌شده', 'Data usage'),
                      size: 15, bold: true)),
                  if (current != null && !hasLimit)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2ACFAE).withValues(alpha: .13),
                        borderRadius: BorderRadius.circular(30)),
                      child: Text(tr('نامحدود', 'Unlimited'),
                        style: const TextStyle(color: Color(0xFF33D9B9),
                          fontSize: 11, fontWeight: FontWeight.bold)),
                    ),
                ]),
                const SizedBox(height: 20),
                // Always show used / total. An unlimited subscription
                // must explicitly read "Unlimited", not "Total usage".
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 9,
                  runSpacing: 4,
                  children: [
                    Text(current == null ? '—' : _formatBytes(used),
                      style: TextStyle(color: ink, fontSize: 30,
                        fontWeight: FontWeight.w800)),
                    Text('/',
                      style: TextStyle(color: sub, fontSize: 20)),
                    Text(current == null ? '—' :
                        hasLimit ? _formatBytes(limit)
                          : tr('نامحدود', 'Unlimited'),
                      style: TextStyle(color: hasLimit ? ink
                        : const Color(0xFF33D9B9), fontSize: 18,
                        fontWeight: FontWeight.w700)),
                  ],
                ),
                const SizedBox(height: 8),
                Row(children: [
                  Icon(Icons.account_balance_wallet_outlined,
                    color: hasLimit ? purple
                      : const Color(0xFF33D9B9), size: 17),
                  const SizedBox(width: 8),
                  Expanded(child: Text(
                    current == null
                      ? tr('باقی‌مانده: نامشخص', 'Remaining: unavailable')
                      : hasLimit
                        ? tr('باقی‌مانده: ${_formatBytes((limit - used).clamp(0, limit).toInt())}',
                             'Remaining: ${_formatBytes((limit - used).clamp(0, limit).toInt())}')
                        : tr('باقی‌مانده: نامحدود', 'Remaining: Unlimited'),
                    style: TextStyle(color: sub, fontSize: 13,
                        fontWeight: FontWeight.w600),
                  )),
                ]),
                const SizedBox(height: 18),
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: LinearProgressIndicator(
                    minHeight: 9,
                    value: hasLimit ? fraction : 0,
                    backgroundColor: purple.withValues(alpha: .13),
                    valueColor: AlwaysStoppedAnimation<Color>(
                      hasLimit && fraction >= .9
                          ? const Color(0xFFFFB26B)
                          : const Color(0xFF6F9FB1)),
                  ),
                ),
                const SizedBox(height: 10),
                txt(current == null
                    ? tr('در حال دریافت حجم از پنل', 'Fetching usage from panel')
                    : hasLimit
                        ? tr('${(fraction * 100).toStringAsFixed(1)}٪ مصرف‌شده',
                            '${(fraction * 100).toStringAsFixed(1)}% used')
                        : tr('بدون سقف ترافیک', 'No traffic cap'),
                    size: 11, color: sub),
              ],
            ),
          ),
          const SizedBox(height: 15),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: glassCard(
              key: const Key('accountExpiryCard'),
              radius: 22,
              padding: const EdgeInsets.all(19),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.calendar_month_rounded, color: purple,
                    size: 25),
                  const SizedBox(height: 14),
                  txt(tr('تاریخ انقضا', 'Expires on'), size: 12, color: sub),
                  const SizedBox(height: 6),
                  Text(expiryText, maxLines: 2,
                    style: TextStyle(fontWeight: FontWeight.bold,
                      color: ink, fontSize: 16)),
                  if (daysLeft != null) ...[
                    const SizedBox(height: 6),
                    Text(daysLeft < 0 ? tr('منقضی‌شده', 'Expired')
                      : tr('${daysLeft + 1} روز باقی‌مانده',
                           '${daysLeft + 1} days remaining'),
                      style: TextStyle(fontSize: 11,
                        color: daysLeft < 0
                          ? const Color(0xFFFFAC80) : sub)),
                  ],
                ],
              ),
            )),
            const SizedBox(width: 12),
            Expanded(child: glassCard(
              key: const Key('accountDeviceCard'),
              radius: 22,
              padding: const EdgeInsets.all(19),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.devices_other_rounded, color: purple,
                    size: 25),
                  const SizedBox(height: 14),
                  txt(tr('دستگاه‌های مجاز', 'Device limit'),
                    size: 12, color: sub),
                  const SizedBox(height: 6),
                  Text(deviceText, style: TextStyle(color: ink,
                    fontSize: 22, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  txt(tr('براساس پلن اشتراک', 'From subscription plan'),
                    size: 11, color: sub),
                ],
              ),
            )),
          ]),
          if (widget.accountError != null) ...[
            const SizedBox(height: 12),
            Text(tr('دریافت اطلاعات حساب ناموفق بود؛ دوباره تلاش کنید.',
                    'Account details unavailable. Please refresh.'),
                style: const TextStyle(color: Colors.orangeAccent)),
          ],
          const SizedBox(height: 18),
          OutlinedButton.icon(
            onPressed: _vpnBusy ? null : _disconnectAndSignOut,
            icon: const Icon(Icons.logout_rounded),
            label: Text(tr('خروج از حساب', 'Sign out')),
          ),
          if (_vpnUp || _vpnBusy || _vpnCleanup)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: txt(tr('با خروج، اتصال VPN ابتدا به‌صورت امن قطع می‌شود.',
                    'Signing out safely disconnects VPN first.'),
                  color: sub, size: 11)),
        ],
      );
    }

    Widget content() => switch (_page) {
      'locations' => locations(),
      'settings' => settings(),
      'account' => account(),
      _ => home(),
    };

    return Directionality(
      key: ValueKey<String>(_rtl ? 'dashboard-rtl' : 'dashboard-ltr'),
      textDirection: _rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
      bottomNavigationBar: iosMobile
          ? SafeArea(
              top: false,
              child: NavigationBar(
                key: const Key('iosBottomNavigation'),
                height: 70,
                backgroundColor: sidebar,
                indicatorColor: purple.withValues(alpha: .26),
                selectedIndex: switch (_page) {
                  'locations' => 1,
                  'settings' => 2,
                  'account' => 3,
                  _ => 0,
                },
                onDestinationSelected: (index) => setState(() {
                  _page = const ['home', 'locations', 'settings', 'account'][index];
                }),
                destinations: [
                  NavigationDestination(
                    icon: const Icon(Icons.bolt_rounded),
                    label: tr('اتصال', 'Connect')),
                  NavigationDestination(
                    icon: const Icon(Icons.place_outlined),
                    label: tr('مکان‌ها', 'Locations')),
                  NavigationDestination(
                    icon: const Icon(Icons.tune_rounded),
                    label: tr('تنظیمات', 'Settings')),
                  NavigationDestination(
                    icon: const Icon(Icons.person_outline_rounded),
                    label: tr('حساب', 'Account')),
                ],
              ),
            )
          : null,
      body: TwinConnectAmbientBackground(
        dark: _dark,
        backgroundColor: sidebar,
        primaryColor: purple,
        secondaryColor: BrandTheme.parse(
          widget.brand.secondaryColor, '#62C1B4'),
        // Sidebar belongs to the reading-direction start edge:
        // Persian -> right; English -> left.
        child: Row(children: [
          if (!iosMobile) sideBar(),
          Expanded(child: SafeArea(child: ListView(
            padding: EdgeInsets.symmetric(
                horizontal: wide ? 30 : 17, vertical: 25),
            children: [
              Center(child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1000),
                child: AnimatedSwitcher(
                  key: const Key('devPageTransition'),
                  duration: const Duration(milliseconds: 360),
                  reverseDuration: const Duration(milliseconds: 210),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, .025),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: KeyedSubtree(
                    key: ValueKey<String>(_page),
                    child: content(),
                  ),
                ),
              )),
            ],
          ))),
        ]),
      ),
      ),
    );
  }
}
