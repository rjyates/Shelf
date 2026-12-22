import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'achievement_watch.dart';
import 'api.dart';
import 'audiobook_screen.dart';
import 'catalogue_cache.dart';
import 'companion.dart';
import 'cover_cache.dart';
import 'connectivity.dart';
import 'display_profile.dart';
import 'eink_reader.dart';
import 'epub_store.dart';
import 'insights_screen.dart';
import 'settings_screen.dart';
import 'session_store.dart';
import 'sync_outbox.dart';
import 'sync_status.dart';

void main() => runApp(const ShelfApp());

/// E-ink first: near-white paper, pure black ink, no mid-gray washes.
const paper = Color(0xffffffff);
const ink = Color(0xff111111);
const hairline = Color(0xff111111);
const soft = Color(0xff333333);

const _minTap = 56.0;

class ShelfApp extends StatefulWidget {
  const ShelfApp({super.key});
  @override
  State<ShelfApp> createState() => _ShelfAppState();
}

class _ShelfAppState extends State<ShelfApp> {
  DisplayProfile? _profile;
  var _ready = false;

  @override
  void initState() {
    super.initState();
    loadDisplayProfile().then((profile) {
      if (mounted) {
        setState(() {
          _profile = profile;
          _ready = true;
        });
      }
    });
  }

  Future<void> _chooseProfile(DisplayProfile profile) async {
    await saveDisplayProfile(profile);
    if (mounted) setState(() => _profile = profile);
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(backgroundColor: paper, body: SizedBox.shrink()),
      );
    }
    final profile = _profile;
    if (profile == null) {
      return MaterialApp(
        title: 'Shelf',
        debugShowCheckedModeBanner: false,
        theme: shelfTheme(disableAnimations: false),
        home: DisplayProfileOnboarding(onChosen: _chooseProfile),
      );
    }
    return MaterialApp(
      title: 'Shelf',
      debugShowCheckedModeBanner: false,
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(disableAnimations: profile.disableAnimations),
          child: child ?? const SizedBox.shrink(),
        );
      },
      theme: shelfTheme(disableAnimations: profile.disableAnimations),
      home: ConnectScreen(profile: profile, onProfileChanged: _chooseProfile),
    );
  }
}

/// Instant routes when e-ink asks for no motion (MediaQuery alone still lets
/// MaterialPageRoute animate on some platforms).
class InstantPageTransitionsBuilder extends PageTransitionsBuilder {
  const InstantPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}

ThemeData shelfTheme({required bool disableAnimations}) {
  final base = _shelfThemeBase;
  if (!disableAnimations) return base;
  return base.copyWith(
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        for (final platform in TargetPlatform.values)
          platform: const InstantPageTransitionsBuilder(),
      },
    ),
  );
}

ThemeData get _shelfThemeBase => ThemeData(
  brightness: Brightness.light,
  scaffoldBackgroundColor: paper,
  fontFamily: 'Plex',
  splashFactory: NoSplash.splashFactory,
  highlightColor: Colors.transparent,
  hoverColor: Colors.transparent,
  dividerColor: hairline,
  colorScheme: const ColorScheme.light(
    primary: ink,
    secondary: soft,
    surface: paper,
    onSurface: ink,
    onPrimary: paper,
    outline: hairline,
  ),
  appBarTheme: const AppBarTheme(
    backgroundColor: paper,
    foregroundColor: ink,
    elevation: 0,
    scrolledUnderElevation: 0,
    titleTextStyle: TextStyle(
      fontFamily: 'Instrument',
      fontSize: 28,
      color: ink,
    ),
  ),
  textTheme: const TextTheme(
    displaySmall: TextStyle(
      fontFamily: 'Instrument',
      fontSize: 40,
      height: 1.15,
      color: ink,
    ),
    headlineSmall: TextStyle(
      fontFamily: 'Instrument',
      fontSize: 26,
      height: 1.2,
      color: ink,
    ),
    bodyLarge: TextStyle(fontSize: 18, height: 1.35, color: ink),
    bodyMedium: TextStyle(fontSize: 16, height: 1.35, color: soft),
    labelLarge: TextStyle(
      fontSize: 17,
      fontWeight: FontWeight.w600,
      color: ink,
    ),
  ),
  inputDecorationTheme: const InputDecorationTheme(
    filled: false,
    border: OutlineInputBorder(
      borderSide: BorderSide(color: hairline, width: 1.5),
      borderRadius: BorderRadius.zero,
    ),
    enabledBorder: OutlineInputBorder(
      borderSide: BorderSide(color: hairline, width: 1.5),
      borderRadius: BorderRadius.zero,
    ),
    focusedBorder: OutlineInputBorder(
      borderSide: BorderSide(color: ink, width: 2),
      borderRadius: BorderRadius.zero,
    ),
    contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 18),
    labelStyle: TextStyle(color: soft, fontSize: 16),
    hintStyle: TextStyle(color: soft),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      backgroundColor: ink,
      foregroundColor: paper,
      disabledBackgroundColor: soft,
      disabledForegroundColor: paper,
      minimumSize: const Size(64, _minTap),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
      textStyle: const TextStyle(
        fontFamily: 'Plex',
        fontSize: 17,
        fontWeight: FontWeight.w600,
      ),
      elevation: 0,
      shadowColor: Colors.transparent,
    ),
  ),
  textButtonTheme: TextButtonThemeData(
    style: TextButton.styleFrom(
      foregroundColor: ink,
      minimumSize: const Size(64, _minTap),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      textStyle: const TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        decoration: TextDecoration.underline,
      ),
    ),
  ),
  iconButtonTheme: IconButtonThemeData(
    style: IconButton.styleFrom(
      foregroundColor: ink,
      minimumSize: const Size(_minTap, _minTap),
      padding: const EdgeInsets.all(12),
    ),
  ),
  progressIndicatorTheme: const ProgressIndicatorThemeData(
    color: ink,
    linearTrackColor: Color(0xffdddddd),
    linearMinHeight: 8,
  ),
  snackBarTheme: const SnackBarThemeData(
    backgroundColor: ink,
    contentTextStyle: TextStyle(color: paper, fontSize: 16),
    behavior: SnackBarBehavior.floating,
    elevation: 0,
  ),
  dialogTheme: const DialogThemeData(
    backgroundColor: paper,
    elevation: 0,
    shape: RoundedRectangleBorder(
      side: BorderSide(color: hairline, width: 1.5),
      borderRadius: BorderRadius.zero,
    ),
  ),
  floatingActionButtonTheme: const FloatingActionButtonThemeData(
    backgroundColor: ink,
    foregroundColor: paper,
    elevation: 0,
    focusElevation: 0,
    hoverElevation: 0,
    highlightElevation: 0,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.zero),
    extendedPadding: EdgeInsets.symmetric(horizontal: 22, vertical: 14),
  ),
);

class DisplayProfileOnboarding extends StatelessWidget {
  const DisplayProfileOnboarding({super.key, required this.onChosen});
  final Future<void> Function(DisplayProfile profile) onChosen;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Are you using an e-ink display?',
              style: Theme.of(context).textTheme.displaySmall,
            ),
            const SizedBox(height: 12),
            Text(
              'E-ink turns motion off for clearer refreshes. You can change this later.',
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            const Spacer(),
            FilledButton(
              onPressed: () => onChosen(DisplayProfile.eink),
              child: const Text('Yes, e-ink'),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => onChosen(DisplayProfile.lcd),
              child: const Text('No, normal screen'),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<void> showDisplayProfilePicker({
  required BuildContext context,
  required DisplayProfile current,
  required Future<void> Function(DisplayProfile profile) onChosen,
  ShelfApi? api,
  Future<void> Function()? onSignOut,
  Future<void> Function()? onScanLibrary,
  Future<void> Function()? onSyncMetadata,
}) => openSettingsScreen(
  context: context,
  current: current,
  onChosen: onChosen,
  api: api,
  onSignOut: onSignOut,
  onScanLibrary: onScanLibrary,
  onSyncMetadata: onSyncMetadata,
);

/// Kept for call sites; opens the Settings page.
Future<void> showShelfSettings({
  required BuildContext context,
  required DisplayProfile current,
  required Future<void> Function(DisplayProfile profile) onChosen,
  ShelfApi? api,
  Future<void> Function()? onSignOut,
  Future<void> Function()? onScanLibrary,
  Future<void> Function()? onSyncMetadata,
}) => openSettingsScreen(
  context: context,
  current: current,
  onChosen: onChosen,
  api: api,
  onSignOut: onSignOut,
  onScanLibrary: onScanLibrary,
  onSyncMetadata: onSyncMetadata,
);

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({
    super.key,
    required this.profile,
    required this.onProfileChanged,
  });
  final DisplayProfile profile;
  final Future<void> Function(DisplayProfile profile) onProfileChanged;
  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _server = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _form = GlobalKey<FormState>();
  final _sessions = SessionStore();
  bool _busy = false;
  bool _restoring = true;
  bool _obscurePassword = true;
  bool _serverReachable = false;
  bool _probingServer = false;
  Timer? _serverProbeTimer;
  int _serverProbeGen = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _server.addListener(_scheduleServerProbe);
    _bootstrap();
  }

  @override
  void dispose() {
    _serverProbeTimer?.cancel();
    _server.removeListener(_scheduleServerProbe);
    _server.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  void _scheduleServerProbe() {
    _serverProbeTimer?.cancel();
    _serverProbeGen++;
    if (_serverReachable || _probingServer) {
      setState(() {
        _serverReachable = false;
        _probingServer = false;
      });
    }
    final text = _server.text.trim();
    if (text.isEmpty) return;
    final gen = _serverProbeGen;
    _serverProbeTimer = Timer(const Duration(milliseconds: 500), () {
      if (gen != _serverProbeGen) return;
      unawaited(_probeServer(text));
    });
  }

  Future<void> _probeServer(String raw) async {
    final gen = _serverProbeGen;
    if (!mounted) return;
    setState(() {
      _probingServer = true;
      _serverReachable = false;
    });
    var ok = false;
    ShelfApi? api;
    try {
      api = ShelfApi(Uri.parse(raw));
      ok = await api.probeReachable();
    } catch (_) {
      ok = false;
    } finally {
      api?.close();
    }
    if (!mounted || gen != _serverProbeGen) return;
    setState(() {
      _probingServer = false;
      _serverReachable = ok;
    });
  }

  Future<void> _bootstrap() async {
    final remembered = await _sessions.rememberedFields();
    if (remembered.server != null) {
      _server.text = remembered.server!;
    }
    if (remembered.username != null) {
      _username.text = remembered.username!;
    }
    final saved = await _sessions.load();
    if (!mounted) {
      return;
    }
    if (saved == null) {
      setState(() => _restoring = false);
      return;
    }
    _server.text = saved.server.toString();
    _username.text = saved.username;
    ShelfApi? api;
    try {
      api = ShelfApi(saved.server)..restoreSession(saved.token);
      try {
        await api.books();
      } on ShelfException catch (error) {
        if (error.statusCode == 401) {
          final password = saved.password;
          if (password != null && password.isNotEmpty) {
            try {
              await api.login(saved.username, password);
              final token = api.sessionToken;
              if (token != null) {
                await _sessions.save(
                  SavedSession(
                    server: saved.server,
                    username: saved.username,
                    token: token,
                    password: password,
                  ),
                );
                if (!mounted) {
                  api.close();
                  return;
                }
                await _openLibrary(api);
                return;
              }
            } catch (_) {
              // Fall through to clear credentials and show the form.
            }
          }
          api.close();
          await _sessions.clearCredentials();
          if (mounted) {
            setState(() {
              _restoring = false;
              _error = 'Your saved session expired. Sign in again.';
            });
          }
          return;
        }
        // Keep the token when the server is unreachable; library works offline.
      }
      if (!mounted) {
        api.close();
        return;
      }
      await _openLibrary(api);
    } catch (_) {
      api?.close();
    }
    if (mounted) {
      setState(() => _restoring = false);
    }
  }

  Future<void> _openLibrary(ShelfApi api) async {
    final offlineRoot = Directory(
      '${(await getApplicationDocumentsDirectory()).path}/shelf_offline',
    );
    await offlineRoot.create(recursive: true);
    if (!mounted) {
      api.close();
      return;
    }
    final revoked = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => LibraryScreen(
          api: api,
          profile: widget.profile,
          onProfileChanged: widget.onProfileChanged,
          outbox: SyncOutbox(offlineRoot),
          epubs: EpubStore(offlineRoot),
        ),
      ),
    );
    if (mounted && revoked == false) {
      setState(
        () => _error = 'Signed out on this phone. Other server sessions could not be revoked.',
      );
    }
  }

  Future<void> _connect() async {
    if (!_form.currentState!.validate()) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    ShelfApi? api;
    try {
      final server = Uri.parse(_server.text.trim());
      final username = _username.text.trim();
      api = ShelfApi(server);
      final password = _password.text;
      await api.login(username, password);
      _password.clear();
      final token = api.sessionToken;
      if (token == null) {
        throw ShelfException('Server did not return a session.');
      }
      await _sessions.save(
        SavedSession(
          server: server,
          username: username,
          token: token,
          password: password,
        ),
      );
      if (!mounted) {
        api.close();
        return;
      }
      await _openLibrary(api);
    } catch (error) {
      api?.close();
      if (mounted) {
        setState(() {
          if (error is ShelfException && error.statusCode == 401) {
            _error = 'Username or password is wrong. Check them and try again.';
          } else if (error is ShelfException) {
            _error = error.message;
          } else {
            _error = 'Could not connect to Shelf.';
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_restoring) {
      return const Scaffold(
        body: SafeArea(child: Center(child: Text('Opening your library…'))),
      );
    }
    final wide = MediaQuery.sizeOf(context).width >= 700;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: wide ? 48 : 24,
              vertical: 28,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: wide ? 520 : 480),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.menu_book_outlined, color: ink, size: 40),
                    const SizedBox(height: 20),
                    Text(
                      'Your reading room.',
                      style: Theme.of(context).textTheme.displaySmall,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Connect to your Shelf server. Create your account in the web app first.',
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 28),
                    TextFormField(
                      controller: _server,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      style: const TextStyle(fontSize: 18, color: ink),
                      decoration: InputDecoration(
                        labelText: 'Server address',
                        hintText: 'https://shelf.example.com',
                        suffixIcon: _probingServer
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: ink,
                                  ),
                                ),
                              )
                            : Checkbox(
                                value: _serverReachable,
                                onChanged: null,
                                semanticLabel: _serverReachable
                                    ? 'Server reachable'
                                    : 'Server not reached yet',
                              ),
                      ),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? 'Enter your server address.'
                          : null,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _username,
                      autocorrect: false,
                      autofillHints: const [AutofillHints.username],
                      style: const TextStyle(fontSize: 18, color: ink),
                      decoration: const InputDecoration(labelText: 'Username'),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? 'Enter your username.'
                          : null,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _password,
                      obscureText: _obscurePassword,
                      autofillHints: const [AutofillHints.password],
                      style: const TextStyle(fontSize: 18, color: ink),
                      decoration: InputDecoration(
                        labelText: 'Password',
                        suffixIcon: IconButton(
                          tooltip: _obscurePassword
                              ? 'Show password'
                              : 'Hide password',
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                      ),
                      validator: (value) => value == null || value.isEmpty
                          ? 'Enter your password.'
                          : null,
                    ),
                    const SizedBox(height: 20),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Text(
                          _error!,
                          style: const TextStyle(
                            fontSize: 16,
                            color: ink,
                            fontWeight: FontWeight.w600,
                          ),
                          semanticsLabel: 'Connection error: $_error',
                        ),
                      ),
                    FilledButton(
                      onPressed: _busy ? null : _connect,
                      child: Text(_busy ? 'Connecting…' : 'Open your library'),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: () => showDisplayProfilePicker(
                        context: context,
                        current: widget.profile,
                        onChosen: widget.onProfileChanged,
                      ),
                      child: const Text('Settings'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.api,
    required this.profile,
    required this.onProfileChanged,
    this.outbox,
    this.epubs,
  });
  final ShelfApi api;
  final DisplayProfile profile;
  final Future<void> Function(DisplayProfile profile) onProfileChanged;
  final SyncOutbox? outbox;
  final EpubStore? epubs;
  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

enum _BrowseTab { all, authors, series, collections }

enum _LibraryLayout { grid, list }

enum _StatusChip { all, open, neverStarted, finished, downloaded }

class _LibraryScreenState extends State<LibraryScreen>
    with WidgetsBindingObserver {
  List<Book> _books = [];
  List<Work> _works = [];
  List<AuthorInfo> _authors = [];
  List<CollectionInfo> _collections = [];
  bool _loading = true;
  bool _offline = false;
  bool _linkOnline = true;
  bool _syncing = false;
  var _pendingOutbox = 0;
  String? _error;
  late DisplayProfile _profile = widget.profile;
  final Set<int> _savedOffline = {};
  String? _filterAuthor;
  String? _filterSeries;
  int? _filterCollectionId;
  String _searchQuery = '';
  _StatusChip _statusChip = _StatusChip.all;
  _BrowseTab _browseTab = _BrowseTab.all;
  late _LibraryLayout _layout = widget.profile == DisplayProfile.eink
      ? _LibraryLayout.list
      : _LibraryLayout.grid;
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;

  /// Book id while Read is downloading/opening — e-ink needs instant tap feedback.
  int? _openingBookId;
  final ValueNotifier<_OpenProgress> _openingProgress = ValueNotifier(
    const _OpenProgress(label: 'Opening…'),
  );
  StreamSubscription<List<ConnectivityResult>>? _connectivity;
  late final AchievementPresenter _achievements = AchievementPresenter(
    widget.api,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_achievements.warm());
    _refresh();
    _connectivity = Connectivity().onConnectivityChanged.listen((results) {
      final online = canReachShelfServer(results, widget.api.base);
      if (mounted) setState(() => _linkOnline = online);
      // Wi-Fi up again is the common Consus/LAN case; flush even if the user
      // never left the library screen.
      if (online) {
        unawaited(_runSync());
      }
    });
    unawaited(_probeLinkOnline());
  }

  Future<void> _probeLinkOnline() async {
    try {
      final results = await Connectivity().checkConnectivity();
      if (!mounted) return;
      setState(
        () => _linkOnline = canReachShelfServer(results, widget.api.base),
      );
    } catch (_) {}
  }

  SyncLinkStatus get _syncStatus {
    if (_syncing) return SyncLinkStatus.syncing;
    if (!_linkOnline) return SyncLinkStatus.offline;
    if (_offline) return SyncLinkStatus.unreachable;
    if (_pendingOutbox > 0) return SyncLinkStatus.pending;
    return SyncLinkStatus.online;
  }

  Future<void> _runSync() async {
    if (_syncing) return;
    if (mounted) setState(() => _syncing = true);
    try {
      await _refresh();
      if (mounted) await _achievements.check(context);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_runSync());
    }
  }

  Future<void> _changeProfile(DisplayProfile profile) async {
    await widget.onProfileChanged(profile);
    if (mounted) {
      setState(() {
        _profile = profile;
        // Prefer list on e-ink when switching profiles mid-session.
        if (profile == DisplayProfile.eink && _layout == _LibraryLayout.grid) {
          _layout = _LibraryLayout.list;
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _connectivity?.cancel();
    _searchDebounce?.cancel();
    _openingProgress.dispose();
    _searchController.dispose();
    widget.api.close();
    super.dispose();
  }

  Future<Set<int>> _cachedEpubs(List<Book> books) async {
    final store = widget.epubs;
    if (store == null) return {};
    final saved = <int>{};
    for (final book in books) {
      if (!book.opensInReader && !book.opensAsAudiobook) continue;
      if (book.format == 'audiolist') {
        if (await store.hasAudiolist(book.id, digest: book.digest)) {
          saved.add(book.id);
        }
        continue;
      }
      final ext = EpubStore.extensionFor(
        isPdf: book.isPdf,
        isCbz: book.isCbz,
        format: book.format,
      );
      if (await store.has(book.id, extension: ext, digest: book.digest)) {
        saved.add(book.id);
      }
    }
    return saved;
  }

  Future<void> _flushOutbox() async {
    final outbox = widget.outbox;
    if (outbox == null) return;
    try {
      await outbox.flush((method, path, body) async {
        await flushShelfWrite(widget.api, method, path, body);
      });
    } catch (_) {
      // Keep remaining queue; next refresh/connectivity event retries.
    }
    await _refreshPendingCount();
  }

  Future<void> _refreshPendingCount() async {
    final outbox = widget.outbox;
    if (outbox == null) return;
    final n = await outbox.length;
    if (mounted) setState(() => _pendingOutbox = n);
  }

  BooksQuery? get _activeQuery {
    final author = _filterAuthor;
    final series = _filterSeries;
    final q = _searchQuery.trim();
    final collectionId = _filterCollectionId;
    // In progress / Never started are progress-based (web shelfState), not SQL open.
    final status = switch (_statusChip) {
      _StatusChip.finished => 'finished',
      _ => null,
    };
    if ((author == null || author.isEmpty) &&
        (series == null || series.isEmpty) &&
        q.isEmpty &&
        collectionId == null &&
        status == null) {
      return null;
    }
    return BooksQuery(
      author: author,
      series: series,
      status: status,
      collectionId: collectionId,
      q: q.isEmpty ? null : q,
    );
  }

  bool get _hasActiveFilters =>
      (_filterAuthor != null && _filterAuthor!.isNotEmpty) ||
      (_filterSeries != null && _filterSeries!.isNotEmpty) ||
      _filterCollectionId != null ||
      _searchQuery.trim().isNotEmpty ||
      _statusChip != _StatusChip.all;

  Directory? get _offlineRoot {
    final epubs = widget.epubs;
    if (epubs != null) return epubs.root;
    return widget.outbox?.root;
  }

  List<Book> _filterBooksLocally(List<Book> books) {
    var out = books;
    final author = _filterAuthor?.trim();
    if (author != null && author.isNotEmpty) {
      out = [
        for (final b in out)
          if (b.author == author) b,
      ];
    }
    final series = _filterSeries?.trim();
    if (series != null && series.isNotEmpty) {
      out = [
        for (final b in out)
          if (b.series == series) b,
      ];
    }
    final q = _searchQuery.trim().toLowerCase();
    if (q.isNotEmpty) {
      out = [
        for (final b in out)
          if (b.title.toLowerCase().contains(q) ||
              b.author.toLowerCase().contains(q))
            b,
      ];
    }
    if (_statusChip == _StatusChip.finished) {
      out = [
        for (final b in out)
          if (b.isFinished) b,
      ];
    }
    // shortcut: collection membership is server-side only; offline keeps unfiltered
    // when that chip alone is active until collections are cached locally.
    return out;
  }

  Future<bool> _openCachedCatalogue() async {
    final root = _offlineRoot;
    if (root == null) return false;
    final cached = await CatalogueCache(root).load();
    if (cached == null) return false;
    var books = cached.books;
    final works = cached.works;
    final outbox = widget.outbox;
    if (outbox != null) {
      // Overlay only — keep durable cache as last server snapshot so a later
      // successful flush cannot leave stale baked progress after the queue drains.
      books = applyOutboxToBooks(books, await outbox.pending());
    }
    books = _filterBooksLocally(books);
    final saved = await _cachedEpubs(books);
    if (!mounted) return false;
    setState(() {
      _books = books;
      _works = works;
      _savedOffline
        ..clear()
        ..addAll(saved);
      _loading = false;
      _offline = true;
      _error = null;
    });
    return true;
  }

  Future<void> _refresh({bool showLoading = false}) async {
    if (showLoading && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final staleOutbox = widget.outbox;
      if (staleOutbox != null) {
        try {
          final shelf = await widget.api.books(null);
          await staleOutbox.dropStaleLocations(shelf, const {});
        } catch (_) {
          // Catalogue lookup is only used to drop stale rewinds.
        }
      }
      await _flushOutbox();
      var books = await widget.api.books(_activeQuery);
      // Works fold audio/readaloud; soft-fail so older servers still list books.
      var works = <Work>[];
      try {
        works = await widget.api.works();
      } catch (_) {}
      var authors = <AuthorInfo>[];
      try {
        authors = await widget.api.authors();
      } catch (_) {}
      var collections = <CollectionInfo>[];
      try {
        collections = await widget.api.collections();
      } catch (_) {}
      // Keep unflushed location/progress visible even when the GET succeeded
      // (flush may have stopped on a transient error after books loaded).
      final serverBooks = books;
      final outbox = widget.outbox;
      if (outbox != null) {
        books = applyOutboxToBooks(books, await outbox.pending());
      }
      final saved = await _cachedEpubs(books);
      final root = _offlineRoot;
      // Only snapshot the unfiltered shelf — filtered GETs are not a full library.
      // Persist server rows (not outbox overlays); pending queue re-applies on load.
      if (root != null && _activeQuery == null) {
        await CatalogueCache(root).save(books: serverBooks, works: works);
        // Cache covers under the offline root so the grid survives long offline.
        unawaited(
          CoverCache(root).prefetchMissing(widget.api, [
            for (final book in serverBooks)
              if (book.hasCover) book.id,
          ]),
        );
      }
      if (mounted) {
        setState(() {
          _books = books;
          _works = works;
          _authors = authors;
          _collections = collections;
          _savedOffline
            ..clear()
            ..addAll(saved);
          _loading = false;
          _offline = false;
          _error = null;
        });
      }
    } catch (error) {
      if (!mounted) return;
      if (ShelfApi.isQueueFailure(error)) {
        if (await _openCachedCatalogue()) return;
        if (_books.isNotEmpty) {
          setState(() {
            _loading = false;
            _offline = true;
            _error = null;
          });
          return;
        }
        setState(() {
          _error = 'Could not reach your server, and no saved library is on this device yet. Connect once while online, or Try again.';
          _loading = false;
          _offline = true;
        });
        return;
      }
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  List<Book> get _catalogueBooks {
    final hide = hiddenEditionIds(_books, works: _works);
    return [
      for (final b in _books)
        if (!hide.contains(b.id)) b,
    ];
  }

  List<Book> get _visibleBooks {
    final books = _catalogueBooks;
    return switch (_statusChip) {
      _StatusChip.open => [
        for (final b in books)
          if (bookIsInProgress(b)) b,
      ],
      _StatusChip.neverStarted => [
        for (final b in books)
          if (bookIsNeverStarted(b)) b,
      ],
      _StatusChip.downloaded => [
        for (final b in books)
          if (_savedOffline.contains(b.id)) b,
      ],
      _ => books,
    };
  }

  bool get _shouldShowContinueRow =>
      _browseTab == _BrowseTab.all &&
      _statusChip == _StatusChip.all &&
      _searchQuery.trim().isEmpty &&
      continueReadingBooks(_catalogueBooks).isNotEmpty;

  List<(String name, int count)> get _seriesEntries {
    final counts = <String, int>{};
    for (final book in _visibleBooks) {
      final series = book.series?.trim();
      if (series == null || series.isEmpty) continue;
      counts[series] = (counts[series] ?? 0) + 1;
    }
    final entries = <(String, int)>[
      for (final e in counts.entries) (e.key, e.value),
    ];
    entries.sort((a, b) => a.$1.toLowerCase().compareTo(b.$1.toLowerCase()));
    return entries;
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 320), () {
      if (!mounted) return;
      setState(() => _searchQuery = value.trim());
      _refresh();
    });
  }

  void _clearFilters() {
    setState(() {
      _filterAuthor = null;
      _filterSeries = null;
      _filterCollectionId = null;
      _searchQuery = '';
      _searchController.clear();
      _statusChip = _StatusChip.all;
      _browseTab = _BrowseTab.all;
    });
    _refresh();
  }

  Future<void> _openSettings() async {
    await openSettingsScreen(
      context: context,
      current: _profile,
      onChosen: _changeProfile,
      api: widget.api,
      achievements: _achievements,
      onSignOut: () async {
        if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
        await _signOut();
      },
      onScanLibrary: () async {
        await _scanLibrary();
      },
      onSyncMetadata: () async {
        final messenger = ScaffoldMessenger.of(context);
        try {
          final n = await widget.api.syncLibraryMetadata();
          if (!mounted) return;
          messenger.showSnackBar(
            SnackBar(content: Text('Queued $n books for metadata sync.')),
          );
        } catch (error) {
          if (!mounted) return;
          messenger.showSnackBar(SnackBar(content: Text(error.toString())));
        }
      },
    );
    if (mounted) await _achievements.check(context);
  }

  Future<void> _openInsights() async {
    await openInsightsScreen(
      context: context,
      api: widget.api,
      achievements: _achievements,
    );
    if (!mounted) return;
    await _achievements.check(context);
  }

  void _openBook(Book book) {
    if (book.opensInReader) {
      _read(book);
    } else if (book.opensAsAudiobook) {
      _listen(book);
    } else if (book.isConvertingAax) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Still converting this AAX to M4B. Pull to refresh.'),
        ),
      );
    } else if (book.aaxConversionFailed) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            book.conversionError ?? 'AAX conversion failed. Check server ffmpeg and SHELF_AAX_TABLES.',
          ),
        ),
      );
    } else {
      _record(book);
    }
  }

  String? _localExtension(Book book) {
    if (!book.opensInReader && !book.opensAsAudiobook) return null;
    return EpubStore.extensionFor(
      isPdf: book.isPdf,
      isCbz: book.isCbz,
      format: book.format,
    );
  }

  Future<void> _mergeAndCombine(Book book) async {
    final candidates = mergeCandidates(book, _books);
    if (candidates.isEmpty || !mounted) return;
    var otherId = candidates.first.id;
    final titleController = TextEditingController(text: book.title);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setLocal) => AlertDialog(
            title: const Text('Merge & Combine'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Pair an EPUB with an audiobook when titles differ, set the '
                    'shared title, then Combine into a read-aloud edition.',
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<int>(
                    initialValue: otherId,
                    decoration: const InputDecoration(labelText: 'Merge with'),
                    items: [
                      for (final other in candidates)
                        DropdownMenuItem(
                          value: other.id,
                          child: Text(
                            '${other.title} · ${other.isEpub ? 'EPUB' : 'Audiobook'}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) setLocal(() => otherId = value);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: titleController,
                    decoration: const InputDecoration(
                      labelText: 'Merged title',
                    ),
                    maxLength: 500,
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Merge & Combine'),
              ),
            ],
          ),
        );
      },
    );
    final mergedTitle = titleController.text.trim();
    titleController.dispose();
    if (confirmed != true || !mounted) return;
    if (mergedTitle.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Enter a merged title.')));
      return;
    }
    final otherMatches = [
      for (final b in _books)
        if (b.id == otherId) b,
    ];
    if (otherMatches.isEmpty) return;
    final other = otherMatches.first;
    final epubBook = book.isEpub
        ? book
        : other.isEpub
        ? other
        : null;
    final audioBook = book.opensAsAudiobook
        ? book
        : other.opensAsAudiobook
        ? other
        : null;
    if (epubBook == null || audioBook == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Merge needs one EPUB and one playable audiobook.'),
        ),
      );
      return;
    }
    try {
      final work = await widget.api.createWork(
        epubBookId: epubBook.id,
        audioBookId: audioBook.id,
        title: mergedTitle,
      );
      await _refresh();
      if (!mounted) return;
      final message = work.isReady
          ? 'Read-aloud ready.'
          : work.isFailed
          ? (work.error ?? 'Alignment failed.')
          : 'Combining in the background — pull to refresh when it finishes.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _addToCollection(Book book) async {
    List<CollectionInfo> collections;
    try {
      collections = await widget.api.collections();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
      return;
    }
    if (!mounted) return;
    final nameController = TextEditingController();
    final choice = await showDialog<Object>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add to collection'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final collection in collections)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(collection.name),
                  subtitle: Text('${collection.bookCount} books'),
                  onTap: () => Navigator.pop(context, collection.id),
                ),
              const Divider(),
              TextField(
                controller: nameController,
                decoration: const InputDecoration(
                  labelText: 'New collection name',
                ),
                textCapitalization: TextCapitalization.words,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final name = nameController.text.trim();
              if (name.isEmpty) return;
              Navigator.pop(context, name);
            },
            child: const Text('Create & add'),
          ),
        ],
      ),
    );
    nameController.dispose();
    if (choice == null || !mounted) return;
    try {
      final collectionId = choice is int
          ? choice
          : await widget.api.createCollection(choice as String);
      await widget.api.updateCollection(collectionId, addBookIds: [book.id]);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Added to collection.')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _scanLibrary() async {
    try {
      final result = await widget.api.scanLibrary();
      await _refresh();
      if (!mounted) return;
      final failed = result.failed.length;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Scan: ${result.imported} imported, ${result.duplicates} duplicates'
            '${failed == 0 ? '' : ', $failed failed'}'
            ' (${result.scanned} scanned).',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _applyScope() async {
    List<ScopeInfo> scopes;
    try {
      scopes = await widget.api.listScopes();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
      return;
    }
    if (!mounted) return;
    if (scopes.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('No saved scopes yet.')));
      return;
    }
    final selected = await showModalBottomSheet<ScopeInfo>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Apply scope')),
            for (final scope in scopes)
              ListTile(
                title: Text(scope.name),
                subtitle: Text(
                  [
                    if (scope.filter.author != null)
                      'author: ${scope.filter.author}',
                    if (scope.filter.series != null)
                      'series: ${scope.filter.series}',
                    if (scope.filter.status != null)
                      'status: ${scope.filter.status}',
                  ].join(' · '),
                ),
                onTap: () => Navigator.pop(context, scope),
              ),
          ],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _filterAuthor = selected.filter.author;
      _filterSeries = selected.filter.series;
      _filterCollectionId = selected.filter.collectionId;
      _searchQuery = selected.filter.query ?? '';
      _searchController.text = _searchQuery;
      _statusChip = switch (selected.filter.status) {
        'open' => _StatusChip.open,
        'finished' => _StatusChip.finished,
        _ => _StatusChip.all,
      };
      _browseTab = _BrowseTab.all;
    });
    await _refresh();
  }

  Future<void> _removeLocalCopy(Book book) async {
    final store = widget.epubs;
    final ext = _localExtension(book);
    if (store == null || ext == null) return;
    try {
      if (book.format == 'audiolist') {
        await store.removeAudiolist(book.id, digest: book.digest);
      } else {
        await store.remove(book.id, extension: ext, digest: book.digest);
      }
      if (mounted) {
        setState(() => _savedOffline.remove(book.id));
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Removed from this device.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _editMetadata(Book book) async {
    final titleController = TextEditingController(text: book.title);
    final authorController = TextEditingController(text: book.author);
    final seriesController = TextEditingController(text: book.series ?? '');
    final seriesIndexController = TextEditingController(
      text: book.seriesIndex == null
          ? ''
          : (book.seriesIndex! % 1 == 0
                ? book.seriesIndex!.toInt().toString()
                : book.seriesIndex!.toString()),
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit metadata'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleController,
                decoration: const InputDecoration(labelText: 'Title'),
                textCapitalization: TextCapitalization.words,
                autofocus: true,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: authorController,
                decoration: const InputDecoration(labelText: 'Author'),
                textCapitalization: TextCapitalization.words,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: seriesController,
                decoration: const InputDecoration(labelText: 'Series'),
                textCapitalization: TextCapitalization.words,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: seriesIndexController,
                decoration: const InputDecoration(labelText: 'Series index'),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    final title = titleController.text.trim();
    final author = authorController.text.trim();
    final series = seriesController.text.trim();
    final seriesIndexRaw = seriesIndexController.text.trim();
    titleController.dispose();
    authorController.dispose();
    seriesController.dispose();
    seriesIndexController.dispose();
    if (saved != true || !mounted) return;
    if (title.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Title cannot be empty.')));
      return;
    }
    double? seriesIndex;
    if (seriesIndexRaw.isNotEmpty) {
      seriesIndex = double.tryParse(seriesIndexRaw);
      if (seriesIndex == null || !seriesIndex.isFinite) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Series index must be a number.')),
        );
        return;
      }
    }
    try {
      await widget.api.updateBook(
        book.id,
        title: title,
        author: author,
        series: series,
        seriesIndex: seriesIndex,
      );
      await _refresh();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Metadata saved.')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _searchMetadata(Book book) async {
    try {
      final results = await widget.api.searchMetadata(
        title: book.title,
        author: book.author,
      );
      if (!mounted) return;
      if (results.isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('No metadata results.')));
        return;
      }
      final chosen = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Metadata results'),
          children: [
            for (final r in results)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, r),
                child: Text(
                  '${r['title'] ?? '(no title)'} · ${r['provider'] ?? ''}',
                ),
              ),
          ],
        ),
      );
      if (chosen == null || !mounted) return;
      await widget.api.applyMetadataCandidate(book.id, chosen, const [
        'title',
        'subtitle',
        'description',
        'authors',
        'genres',
        'publisher',
        'isbn13',
        'cover',
        'series_name',
        'series_index',
      ]);
      await _refresh();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Metadata applied.')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _manage(Book book) async {
    final hasLocal = _savedOffline.contains(book.id);
    final canMerge = mergeCandidates(book, _books).isNotEmpty;
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Manage book'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(book.title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            Text(switch (book.readingStatus) {
              'finished' => 'This book is marked finished.',
              'unfinished' => 'Marked unfinished — not counting as a re-read.',
              'rereading' => 'Marked as re-reading.',
              _ => 'Catalogue tools for this book.',
            }, style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Edit title & author'),
              subtitle: const Text(
                'Change how this book appears on your shelf',
              ),
              onTap: () => Navigator.pop(context, 'edit-meta'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Auto-fill metadata'),
              subtitle: const Text(
                'Pull from enabled providers via field rules',
              ),
              onTap: () => Navigator.pop(context, 'autofill'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Search metadata'),
              subtitle: const Text('Pick a provider result and apply'),
              onTap: () => Navigator.pop(context, 'meta-search'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Refresh metadata'),
              subtitle: const Text('Queue a provider refresh for this book'),
              onTap: () => Navigator.pop(context, 'meta-refresh'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Add to collection'),
              subtitle: const Text('Pick an existing collection or create one'),
              onTap: () => Navigator.pop(context, 'collection'),
            ),
            if (!book.isFinished) ...[
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Mark as finished'),
                subtitle: const Text('Sets progress to 100%'),
                onTap: () => Navigator.pop(context, 'finish'),
              ),
            ] else ...[
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Mark as unfinished'),
                subtitle: const Text('Closed without a re-read'),
                onTap: () => Navigator.pop(context, 'unfinished'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Mark as re-reading'),
                subtitle: const Text('Reopens for another pass'),
                onTap: () => Navigator.pop(context, 'rereading'),
              ),
            ],
            if (findCompanionEdition(book, _books) != null) ...[
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  book.opensAsAudiobook
                      ? 'Open ebook companion'
                      : 'Open audiobook companion',
                ),
                subtitle: const Text(
                  'Same title on the shelf — opens the other edition',
                ),
                onTap: () => Navigator.pop(context, 'companion'),
              ),
            ],
            if (canMerge) ...[
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Merge & Combine'),
                subtitle: const Text(
                  'Pair EPUB + audiobook when titles differ, then align',
                ),
                onTap: () => Navigator.pop(context, 'merge'),
              ),
            ],
            if (book.opensAsAudiobook && !hasLocal) ...[
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Download for offline'),
                subtitle: const Text(
                  'Save tracks on this device; Listen can stream without this',
                ),
                onTap: () => Navigator.pop(context, 'download-offline'),
              ),
            ],
            if (hasLocal) ...[
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Remove from this device'),
                subtitle: const Text(
                  'Frees local storage; the library copy stays on the server',
                ),
                onTap: () => Navigator.pop(context, 'remove-local'),
              ),
            ],
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Remove from library'),
              subtitle: const Text('Deletes the server copy permanently'),
              onTap: () => Navigator.pop(context, 'remove'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'edit-meta') {
      await _editMetadata(book);
      return;
    }
    if (action == 'autofill') {
      try {
        await widget.api.autofillBookMetadata(book.id);
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Auto-fill finished.')));
        }
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(error.toString())));
        }
      }
      return;
    }
    if (action == 'meta-refresh') {
      try {
        await widget.api.refreshBookMetadata(book.id);
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('Refresh queued.')));
        }
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(error.toString())));
        }
      }
      return;
    }
    if (action == 'meta-search') {
      await _searchMetadata(book);
      return;
    }
    if (action == 'collection') {
      await _addToCollection(book);
      return;
    }
    if (action == 'merge') {
      await _mergeAndCombine(book);
      return;
    }
    if (action == 'companion') {
      final companion = findCompanionEdition(book, _books);
      if (companion == null) return;
      if (companion.opensAsAudiobook) {
        await _listen(companion);
      } else if (companion.opensInReader) {
        await _read(companion);
      }
      return;
    }
    if (action == 'download-offline') {
      await _downloadAudiobookOffline(book);
      return;
    }
    if (action == 'remove-local') {
      await _removeLocalCopy(book);
      return;
    }
    if (action == 'finish' || action == 'unfinished' || action == 'rereading') {
      try {
        switch (action) {
          case 'finish':
            await widget.api.markFinished(book.id);
          case 'unfinished':
            await widget.api.markUnfinished(book.id);
          case 'rereading':
            await widget.api.markRereading(book.id);
        }
        await _refresh();
        if (mounted) {
          final label = switch (action) {
            'finish' => 'Marked as finished.',
            'unfinished' => 'Marked as unfinished.',
            _ => 'Marked as re-reading.',
          };
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(label)));
        }
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(error.toString())));
        }
      }
      return;
    }
    if (action != 'remove') return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove this book?'),
        content: Text(
          '${book.title} will be deleted from your library, including the '
          'stored file, reading position, bookmarks, and annotations. '
          'This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove permanently'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.api.deleteBook(book.id);
      final ext = _localExtension(book);
      if (ext != null) {
        await widget.epubs?.remove(
          book.id,
          extension: ext,
          digest: book.digest,
        );
      }
      await _refresh();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Book removed.')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _downloadAudiobookOffline(Book book) async {
    if (!book.opensAsAudiobook) return;
    if (_openingBookId != null) return;
    final epubs = widget.epubs;
    if (epubs == null) return;
    final online = canReachShelfServer(
      await Connectivity().checkConnectivity(),
      widget.api.base,
    );
    if (!online) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Connect to download for offline play.'),
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    _openingProgress.value = const _OpenProgress(
      label: 'Downloading…',
      downloading: true,
    );
    setState(() => _openingBookId = book.id);
    var prepareDialogOpen = true;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) {
          return PopScope(
            canPop: false,
            child: AlertDialog(
              content: ValueListenableBuilder<_OpenProgress>(
                valueListenable: _openingProgress,
                builder: (_, progress, _) => _OpenProgressBody(progress),
              ),
            ),
          );
        },
      ),
    );
    await Future<void>.delayed(Duration.zero);
    void closePrepareDialog() {
      if (!prepareDialogOpen || !mounted) return;
      prepareDialogOpen = false;
      final nav = Navigator.of(context, rootNavigator: true);
      if (nav.canPop()) nav.pop();
    }

    try {
      if (book.format == 'audiolist') {
        final manifest = await widget.api.audiobookManifest(book.id);
        final assets =
            (manifest['assets'] as List?)
                ?.whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList() ??
            const <Map<String, dynamic>>[];
        if (assets.isEmpty) {
          throw ShelfException('This audiobook has no playable tracks.');
        }
        final dir = epubs.audiolistDir(book.id, digest: book.digest);
        await dir.create(recursive: true);
        await File('${dir.path}/manifest.json')
            .writeAsString(jsonEncode(manifest), flush: true);
        for (var i = 0; i < assets.length; i++) {
          final asset = assets[i];
          final assetId = asset['assetId']?.toString() ?? '$i';
          final format = asset['format']?.toString() ?? 'mp3';
          final dest = epubs.audiolistTrackFile(
            book.id,
            assetId,
            format,
            digest: book.digest,
          );
          _openingProgress.value = _OpenProgress(
            label: 'Track ${i + 1} of ${assets.length}…',
            downloading: true,
          );
          await widget.api.downloadAudiobookAssetToFile(
            book.id,
            assetId,
            dest,
            onProgress: (received, total) {
              _openingProgress.value = _OpenProgress(
                label:
                    'Track ${i + 1} of ${assets.length} · ${formatDownloadProgress(received, total)}',
                downloading: true,
                received: received,
                total: total,
              );
            },
          );
        }
        await epubs.markAudiolistComplete(book.id, digest: book.digest);
      } else {
        final ext = _localExtension(book)!;
        await epubs.saveViaDownload(
          book.id,
          (dest) => widget.api.downloadBookToFile(
            book.id,
            dest,
            onProgress: (received, total) {
              _openingProgress.value = _OpenProgress(
                label: formatDownloadProgress(received, total),
                downloading: true,
                received: received,
                total: total,
              );
            },
          ),
          extension: ext,
          digest: book.digest,
        );
      }
      if (book.hasCover) {
        unawaited(CoverCache(epubs.root).ensure(widget.api, book.id));
      }
      closePrepareDialog();
      if (mounted) {
        setState(() => _savedOffline.add(book.id));
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Saved for offline listening.')),
        );
      }
    } catch (error) {
      closePrepareDialog();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _openingBookId = null);
    }
  }

  Future<void> _listen(Book book) async {
    if (!book.opensAsAudiobook) return;
    if (_openingBookId != null) return;
    final epubs = widget.epubs;
    if (epubs == null) return;
    _openingProgress.value = const _OpenProgress(label: 'Opening…');
    setState(() => _openingBookId = book.id);
    var prepareDialogOpen = true;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) {
          return PopScope(
            canPop: false,
            child: AlertDialog(
              content: ValueListenableBuilder<_OpenProgress>(
                valueListenable: _openingProgress,
                builder: (_, progress, _) => _OpenProgressBody(progress),
              ),
            ),
          );
        },
      ),
    );
    await Future<void>.delayed(Duration.zero);
    void closePrepareDialog() {
      if (!prepareDialogOpen || !mounted) return;
      prepareDialogOpen = false;
      final nav = Navigator.of(context, rootNavigator: true);
      if (nav.canPop()) nav.pop();
    }

    try {
      final online = canReachShelfServer(
        await Connectivity().checkConnectivity(),
        widget.api.base,
      );
      final isList = book.format == 'audiolist';
      final cached = isList
          ? await epubs.hasAudiolist(book.id, digest: book.digest)
          : await epubs.has(
              book.id,
              extension: _localExtension(book)!,
              digest: book.digest,
            );
      if (!cached && !online) {
        closePrepareDialog();
        if (mounted) {
          setState(() => _openingBookId = null);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Download for offline first, or connect to stream.',
              ),
            ),
          );
        }
        return;
      }
      closePrepareDialog();
      if (!mounted) return;
      final local = (!isList && cached)
          ? epubs.fileFor(
              book.id,
              extension: _localExtension(book)!,
              digest: book.digest,
            )
          : null;
      final tracksDir = (isList && cached)
          ? epubs.audiolistDir(book.id, digest: book.digest)
          : null;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AudiobookScreen(
            api: widget.api,
            book: book,
            localFile: local,
            localTracksDir: tracksDir,
            covers: CoverCache(epubs.root),
            achievements: _achievements,
            outbox: widget.outbox,
          ),
        ),
      );
      await _refresh();
      if (mounted) await _achievements.check(context);
    } catch (error) {
      closePrepareDialog();
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _openingBookId = null);
    }
  }

  Future<void> _import() async {
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          const XTypeGroup(
            label: 'Books and audiobooks',
            extensions: [
              'epub',
              'mp3',
              'm4b',
              'aax',
              'opus',
              'ogg',
              'flac',
              'zip',
            ],
            uniformTypeIdentifiers: [
              'org.idpf.epub-container',
              'public.mp3',
              'com.apple.m4b-audio',
              'public.mpeg-4-audio',
              'public.ogg-audio',
              'org.xiph.flac',
              'public.zip-archive',
            ],
          ),
        ],
      );
      if (file == null) return;
      final duplicate = await widget.api.importEpub(
        await file.readAsBytes(),
        filename: file.name,
      );
      await _refresh();
      if (mounted) {
        const audioExts = [
          '.mp3',
          '.m4b',
          '.aax',
          '.opus',
          '.ogg',
          '.flac',
          '.zip',
        ];
        final lower = file.name.toLowerCase();
        final kind = audioExts.any(lower.endsWith) ? 'audiobook' : 'EPUB';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              duplicate
                  ? 'This $kind is already in your library.'
                  : '${kind == 'EPUB' ? 'EPUB' : 'Audiobook'} imported.',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _read(Book book) async {
    final epubs = widget.epubs;
    if (epubs == null || !book.opensInReader) return;
    if (_openingBookId != null) return;
    // Paint tap feedback before any await — e-ink refresh is slow enough that
    // a delayed spinner looks like a missed tap.
    _openingProgress.value = const _OpenProgress(label: 'Opening…');
    setState(() => _openingBookId = book.id);
    var prepareDialogOpen = true;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) {
          return PopScope(
            canPop: false,
            child: AlertDialog(
              content: ValueListenableBuilder<_OpenProgress>(
                valueListenable: _openingProgress,
                builder: (_, progress, _) => _OpenProgressBody(progress),
              ),
            ),
          );
        },
      ),
    );
    // Let the dialog route mount on this frame before cache/download work.
    await Future<void>.delayed(Duration.zero);
    void closePrepareDialog() {
      if (!prepareDialogOpen || !mounted) return;
      prepareDialogOpen = false;
      final nav = Navigator.of(context, rootNavigator: true);
      if (nav.canPop()) nav.pop();
    }

    try {
      final online = canReachShelfServer(
        await Connectivity().checkConnectivity(),
        widget.api.base,
      );
      final ext = EpubStore.extensionFor(isPdf: book.isPdf, isCbz: book.isCbz);
      var cached = await epubs.has(
        book.id,
        extension: ext,
        digest: book.digest,
      );
      if (!cached) {
        if (!online) {
          closePrepareDialog();
          if (mounted) {
            setState(() => _openingBookId = null);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Save offline first to read without a connection.',
                ),
              ),
            );
          }
          return;
        }
        _openingProgress.value = const _OpenProgress(
          label: 'Downloading…',
          downloading: true,
        );
        try {
          await epubs.saveViaDownload(
            book.id,
            (dest) => widget.api.downloadBookToFile(
              book.id,
              dest,
              onProgress: (received, total) {
                _openingProgress.value = _OpenProgress(
                  label: formatDownloadProgress(received, total),
                  downloading: true,
                  received: received,
                  total: total,
                );
              },
            ),
            extension: ext,
            digest: book.digest,
          );
          cached = true;
          if (book.hasCover) {
            unawaited(CoverCache(epubs.root).ensure(widget.api, book.id));
          }
          if (mounted) setState(() => _savedOffline.add(book.id));
        } catch (error) {
          closePrepareDialog();
          if (mounted) {
            setState(() => _openingBookId = null);
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(error.toString())));
          }
          return;
        }
      }
      if (!mounted || !cached) {
        closePrepareDialog();
        if (mounted) setState(() => _openingBookId = null);
        return;
      }
      _openingProgress.value = const _OpenProgress(label: 'Opening…');
      closePrepareDialog();
      if (mounted) setState(() => _openingBookId = null);
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => EinkReaderScreen(
            api: widget.api,
            book: book,
            epubs: epubs,
            outbox: widget.outbox,
            achievements: _achievements,
          ),
        ),
      );
      await _refresh();
      if (mounted) await _achievements.check(context);
    } catch (error) {
      closePrepareDialog();
      if (mounted) {
        setState(() => _openingBookId = null);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _record(Book book) async {
    final pages = await showDialog<int>(
      context: context,
      builder: (_) => ProgressDialog(book: book),
    );
    if (pages == null) {
      return;
    }
    try {
      await widget.api.progress(book, pages);
      await _refresh();
    } catch (error) {
      if (ShelfApi.isQueueFailure(error) && widget.outbox != null) {
        await widget.outbox!.enqueue(
          method: 'POST',
          path: 'books/${book.id}/progress',
          body: {'pages_read': pages},
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Saved offline. Will sync when you refresh.'),
            ),
          );
        }
        return;
      }
      if (mounted) {
        setState(() => _error = error.toString());
      }
    }
  }

  Future<void> _signOut() async {
    var revoked = true;
    try {
      await widget.api.logout();
    } catch (_) {
      revoked = false;
    }
    await SessionStore().clearCredentials();
    if (mounted) {
      Navigator.pop(context, revoked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 700;
    final pad = wide ? 40.0 : 16.0;
    final gridCols = width >= 1100
        ? 6
        : width >= 700
        ? 4
        : 3;
    final books = _visibleBooks;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('shelf'),
        actions: [
          SyncStatusButton(status: _syncStatus, onPressed: _runSync),
          IconButton(
            tooltip: 'Apply scope',
            onPressed: _applyScope,
            icon: const Icon(Icons.filter_alt_outlined, size: 26),
          ),
          IconButton(
            tooltip: 'Insights',
            onPressed: _openInsights,
            icon: const Icon(Icons.insights_outlined, size: 26),
          ),
          IconButton(
            tooltip: 'Settings',
            onPressed: _openSettings,
            icon: const Icon(Icons.settings_outlined, size: 28),
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1.5, color: hairline),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _import,
        label: const Text('Add book'),
        icon: const Icon(Icons.add, size: 28),
      ),
      body: RefreshIndicator(
        color: ink,
        backgroundColor: paper,
        onRefresh: _runSync,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 16, pad, 8),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      libraryReadingBlurb(books),
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _searchController,
                      decoration: InputDecoration(
                        labelText: 'Search title or author',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: _searchController.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Clear search',
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                  _refresh();
                                },
                                icon: const Icon(Icons.clear),
                              ),
                      ),
                      textInputAction: TextInputAction.search,
                      onChanged: _onSearchChanged,
                      onSubmitted: (value) {
                        _searchDebounce?.cancel();
                        setState(() => _searchQuery = value.trim());
                        _refresh();
                      },
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final chip in _StatusChip.values)
                          FilterChip(
                            label: Text(switch (chip) {
                              _StatusChip.all => 'All',
                              _StatusChip.open => 'In progress',
                              _StatusChip.neverStarted => 'Never started',
                              _StatusChip.finished => 'Finished',
                              _StatusChip.downloaded => 'Downloaded',
                            }),
                            selected: _statusChip == chip,
                            onSelected: (_) {
                              setState(() => _statusChip = chip);
                              _refresh();
                            },
                            selectedColor: ink,
                            showCheckmark: false,
                            labelStyle: TextStyle(
                              color: _statusChip == chip ? paper : ink,
                              fontWeight: FontWeight.w600,
                            ),
                            backgroundColor: paper,
                            side: const BorderSide(color: ink, width: 1.5),
                            shape: const RoundedRectangleBorder(),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final tab in _BrowseTab.values)
                                ChoiceChip(
                                  label: Text(switch (tab) {
                                    _BrowseTab.all => 'All',
                                    _BrowseTab.authors => 'Authors',
                                    _BrowseTab.series => 'Series',
                                    _BrowseTab.collections => 'Collections',
                                  }),
                                  selected: _browseTab == tab,
                                  onSelected: (_) {
                                    setState(() => _browseTab = tab);
                                  },
                                  selectedColor: ink,
                                  labelStyle: TextStyle(
                                    color: _browseTab == tab ? paper : ink,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  backgroundColor: paper,
                                  side: const BorderSide(
                                    color: ink,
                                    width: 1.5,
                                  ),
                                  shape: const RoundedRectangleBorder(),
                                  showCheckmark: false,
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: _layout == _LibraryLayout.grid
                              ? 'List view'
                              : 'Grid view',
                          onPressed: () {
                            setState(() {
                              _layout = _layout == _LibraryLayout.grid
                                  ? _LibraryLayout.list
                                  : _LibraryLayout.grid;
                            });
                          },
                          icon: Icon(
                            _layout == _LibraryLayout.grid
                                ? Icons.view_list_outlined
                                : Icons.grid_view_outlined,
                            size: 26,
                          ),
                        ),
                      ],
                    ),
                    if (_hasActiveFilters) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: _clearFilters,
                          child: const Text('Clear filters'),
                        ),
                      ),
                    ],
                    if (_filterAuthor != null ||
                        _filterSeries != null ||
                        _filterCollectionId != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        [
                          if (_filterAuthor != null) 'Author: $_filterAuthor',
                          if (_filterSeries != null) 'Series: $_filterSeries',
                          if (_filterCollectionId != null)
                            'Collection: ${_collections.where((c) => c.id == _filterCollectionId).map((c) => c.name).firstOrNull ?? '#$_filterCollectionId'}',
                        ].join(' · '),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                    const SizedBox(height: 12),
                    const Divider(height: 1, thickness: 1.5, color: hairline),
                  ],
                ),
              ),
            ),
            if (_offline && !_loading && _error == null)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 8, pad, 0),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Offline — downloaded books still open. Progress syncs when you reconnect.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: () => _refresh(showLoading: true),
                        child: const Text('Try again'),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
              ),
            if (_loading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: SizedBox(
                    width: 36,
                    height: 36,
                    child: CircularProgressIndicator(strokeWidth: 3),
                  ),
                ),
              )
            else if (_error != null)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 12, pad, 120),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _error!,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: () => _refresh(showLoading: true),
                        child: const Text('Try again'),
                      ),
                    ],
                  ),
                ),
              )
            else if (_browseTab == _BrowseTab.authors)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 8, pad, 120),
                sliver: SliverList.separated(
                  itemCount: _authors.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, thickness: 1, color: hairline),
                  itemBuilder: (context, index) {
                    final author = _authors[index];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(author.name),
                      subtitle: Text('${author.bookCount} books'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () {
                        setState(() {
                          _filterAuthor = author.name;
                          _browseTab = _BrowseTab.all;
                        });
                        _refresh();
                      },
                    );
                  },
                ),
              )
            else if (_browseTab == _BrowseTab.series)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 8, pad, 120),
                sliver: _seriesEntries.isEmpty
                    ? const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.symmetric(vertical: 32),
                          child: Text('No series metadata in this view yet.'),
                        ),
                      )
                    : SliverList.separated(
                        itemCount: _seriesEntries.length,
                        separatorBuilder: (_, _) => const Divider(
                          height: 1,
                          thickness: 1,
                          color: hairline,
                        ),
                        itemBuilder: (context, index) {
                          final entry = _seriesEntries[index];
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(entry.$1),
                            subtitle: Text('${entry.$2} books'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () {
                              setState(() {
                                _filterSeries = entry.$1;
                                _browseTab = _BrowseTab.all;
                              });
                              _refresh();
                            },
                          );
                        },
                      ),
              )
            else if (_browseTab == _BrowseTab.collections)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 8, pad, 120),
                sliver: _collections.isEmpty
                    ? const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.symmetric(vertical: 32),
                          child: Text(
                            'No collections yet. Add one from Manage book.',
                          ),
                        ),
                      )
                    : SliverList.separated(
                        itemCount: _collections.length,
                        separatorBuilder: (_, _) => const Divider(
                          height: 1,
                          thickness: 1,
                          color: hairline,
                        ),
                        itemBuilder: (context, index) {
                          final collection = _collections[index];
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(collection.name),
                            subtitle: Text('${collection.bookCount} books'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () {
                              setState(() {
                                _filterCollectionId = collection.id;
                                _browseTab = _BrowseTab.all;
                              });
                              _refresh();
                            },
                          );
                        },
                      ),
              )
            else ...[
              if (_shouldShowContinueRow)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(pad, 8, pad, 4),
                  sliver: SliverToBoxAdapter(
                    child: _ContinueReadingRow(
                      api: widget.api,
                      covers: _offlineRoot == null
                          ? null
                          : CoverCache(_offlineRoot!),
                      books: continueReadingBooks(_catalogueBooks),
                      openingBookId: _openingBookId,
                      onOpen: _openBook,
                    ),
                  ),
                ),
              if (books.isEmpty)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(pad, 24, pad, 120),
                  sliver: const SliverToBoxAdapter(
                    child: Text(
                      'Your next chapter starts here. Add a book with Add book.',
                      style: TextStyle(fontSize: 18),
                    ),
                  ),
                )
              else if (_layout == _LibraryLayout.list)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(pad, 8, pad, 120),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final book = books[index];
                      return _BookTile(
                        api: widget.api,
                        covers: _offlineRoot == null
                            ? null
                            : CoverCache(_offlineRoot!),
                        book: book,
                        wide: wide,
                        savedOffline: _savedOffline.contains(book.id),
                        opening: _openingBookId == book.id,
                        openBusy: _openingBookId != null,
                        onOpen: () => _openBook(book),
                        onManage: () => _manage(book),
                      );
                    }, childCount: books.length),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(pad, 8, pad, 120),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: gridCols,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: wide ? 0.62 : 0.58,
                    ),
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final book = books[index];
                      return _CoverGridTile(
                        api: widget.api,
                        covers: _offlineRoot == null
                            ? null
                            : CoverCache(_offlineRoot!),
                        book: book,
                        savedOffline: _savedOffline.contains(book.id),
                        opening: _openingBookId == book.id,
                        onOpen: () => _openBook(book),
                        onManage: () => _manage(book),
                      );
                    }, childCount: books.length),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _OpenProgress {
  const _OpenProgress({
    required this.label,
    this.downloading = false,
    this.received = 0,
    this.total,
  });
  final String label;
  final bool downloading;
  final int received;
  final int? total;

  double? get fraction {
    final t = total;
    if (t == null || t <= 0) return null;
    return (received / t).clamp(0.0, 1.0);
  }
}

class _OpenProgressBody extends StatelessWidget {
  const _OpenProgressBody(this.progress);
  final _OpenProgress progress;

  @override
  Widget build(BuildContext context) {
    final fraction = progress.fraction;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(progress.label),
        if (progress.downloading) ...[
          const SizedBox(height: 16),
          if (fraction != null)
            LinearProgressIndicator(
              value: fraction,
              minHeight: 8,
              backgroundColor: paper,
              color: ink,
              borderRadius: BorderRadius.zero,
            )
          else
            const Center(
              child: SizedBox(
                width: 36,
                height: 36,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
            ),
        ],
      ],
    );
  }
}

class _ContinueReadingRow extends StatelessWidget {
  const _ContinueReadingRow({
    required this.api,
    required this.books,
    required this.onOpen,
    this.covers,
    this.openingBookId,
  });
  final ShelfApi api;
  final CoverCache? covers;
  final List<Book> books;
  final int? openingBookId;
  final void Function(Book book) onOpen;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'CONTINUE READING',
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(letterSpacing: 0.06 * 14, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 148,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: books.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final book = books[index];
              final opening = openingBookId == book.id;
              return SizedBox(
                width: 72,
                child: InkWell(
                  onTap: opening ? null : () => onOpen(book),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: 72,
                        height: 104,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(color: ink, width: 1.5),
                          ),
                          child: BookCoverImage(
                            api: api,
                            bookId: book.id,
                            hasCover: book.hasCover,
                            cache: covers,
                            fit: BoxFit.cover,
                            placeholder: const ColoredBox(
                              color: paper,
                              child: Icon(Icons.menu_book_outlined, size: 28),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Expanded(
                        child: Text(
                          book.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _CoverGridTile extends StatelessWidget {
  const _CoverGridTile({
    required this.api,
    required this.book,
    required this.savedOffline,
    required this.onOpen,
    required this.onManage,
    this.covers,
    this.opening = false,
  });
  final ShelfApi api;
  final CoverCache? covers;
  final Book book;
  final bool savedOffline;
  final bool opening;
  final VoidCallback onOpen;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final progress = book.isImported
        ? book.percentage
        : book.pagesRead / book.totalPages!;
    final showLocalIcon = book.opensInReader || book.opensAsAudiobook;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: hairline, width: 1.5),
      ),
      child: Material(
        color: paper,
        child: InkWell(
          onTap: opening ? null : onOpen,
          onLongPress: onManage,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    BookCoverImage(
                      api: api,
                      bookId: book.id,
                      hasCover: book.hasCover,
                      cache: covers,
                      fit: BoxFit.cover,
                      placeholder: const ColoredBox(
                        color: paper,
                        child: Icon(Icons.menu_book_outlined, size: 40),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: SizedBox(
                        height: 4,
                        child: FractionallySizedBox(
                          widthFactor: progress.clamp(0.0, 1.0),
                          heightFactor: 1,
                          alignment: Alignment.centerLeft,
                          child: const ColoredBox(color: ink),
                        ),
                      ),
                    ),
                    if (showLocalIcon)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: paper,
                            border: Border.all(color: ink, width: 1.5),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(2),
                            child: _LocalCopyIcon(
                              downloaded: savedOffline,
                              forAudiobook: book.opensAsAudiobook,
                            ),
                          ),
                        ),
                      ),
                    if (opening)
                      const ColoredBox(
                        color: Color(0x99111111),
                        child: Center(
                          child: SizedBox(
                            width: 28,
                            height: 28,
                            child: CircularProgressIndicator(
                              strokeWidth: 3,
                              color: paper,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                child: Text(
                  book.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        book.author.isEmpty ? 'Unknown author' : book.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      tooltip: 'Manage book',
                      onPressed: onManage,
                      icon: const Icon(Icons.more_horiz, size: 20),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BookTile extends StatelessWidget {
  const _BookTile({
    required this.api,
    required this.book,
    required this.wide,
    required this.savedOffline,
    required this.onOpen,
    required this.onManage,
    this.covers,
    this.opening = false,
    this.openBusy = false,
  });
  final ShelfApi api;
  final CoverCache? covers;
  final Book book;
  final bool wide;
  final bool savedOffline;
  final bool opening;
  final bool openBusy;
  final VoidCallback onOpen;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final progress = book.isImported
        ? book.percentage
        : book.pagesRead / book.totalPages!;
    final formatLabel = switch (book.format) {
      'pdf' => 'PDF',
      'cbz' => 'CBZ',
      'cbr' => 'CBR',
      'cb7' => 'CB7',
      'djvu' => 'DjVu',
      'mp3' ||
      'm4b' ||
      'aax' ||
      'opus' ||
      'ogg' ||
      'flac' ||
      'audiozip' ||
      'audiolist' => 'Audiobook',
      'epub' => 'EPUB',
      _ =>
        book.isPdf
            ? 'PDF'
            : book.isCbz
            ? 'CBZ'
            : book.isEpub
            ? 'EPUB'
            : book.isAudio
            ? 'Audiobook'
            : null,
    };
    final progressLabel = formatLabel != null
        ? '${progressPercent(book.percentage)}% ${book.isAudio ? 'played' : 'read'} · $formatLabel'
        : '${book.pagesRead} / ${book.totalPages} pages';
    final action = opening
        ? 'Opening…'
        : book.opensInReader
        ? 'Read book'
        : book.opensAsAudiobook
        ? 'Listen'
        : book.isConvertingAax
        ? 'Converting…'
        : book.aaxConversionFailed
        ? 'Conversion failed'
        : 'Record progress';
    final showLocalIcon = book.opensInReader || book.opensAsAudiobook;
    final cover = book.hasCover
        ? BookCoverImage(
            api: api,
            bookId: book.id,
            hasCover: true,
            cache: covers,
            width: wide ? 110 : 88,
            height: wide ? 160 : 128,
            fit: BoxFit.cover,
            placeholder: const Icon(
              Icons.menu_book_outlined,
              size: 48,
              color: ink,
            ),
          )
        : null;

    final textBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                book.title,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            if (showLocalIcon) ...[
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: _LocalCopyIcon(
                  downloaded: savedOffline,
                  forAudiobook: book.opensAsAudiobook,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        Text(
          book.author.isEmpty ? 'Author not recorded' : book.author,
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        const SizedBox(height: 14),
        Semantics(
          label: book.isImported
              ? '${book.title}: ${progressPercent(book.percentage)}% read'
              : '${book.title}: ${book.pagesRead} of ${book.totalPages} pages',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 10,
                width: double.infinity,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: hairline, width: 1.5),
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: progress.clamp(0.0, 1.0),
                      heightFactor: 1,
                      child: const ColoredBox(color: ink),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                progressLabel,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: openBusy && !opening ? null : (opening ? null : onOpen),
            child: Text(action),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: onManage,
            child: const Text('Manage book'),
          ),
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: hairline, width: 1.5),
        ),
        child: Material(
          color: paper,
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: EdgeInsets.all(wide ? 20 : 16),
              child: wide && cover != null
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        cover,
                        const SizedBox(width: 20),
                        Expanded(child: textBlock),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (cover != null) ...[
                          cover,
                          const SizedBox(height: 16),
                        ],
                        textBlock,
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// High-contrast local-copy badge for e-ink (no mid-grays / soft fills).
/// Downloaded: filled tray + check. Not downloaded: outline tray + down arrow.
class _LocalCopyIcon extends StatelessWidget {
  const _LocalCopyIcon({required this.downloaded, this.forAudiobook = false});
  final bool downloaded;
  final bool forAudiobook;

  @override
  Widget build(BuildContext context) {
    final label = downloaded
        ? 'Downloaded to this device'
        : forAudiobook
        ? 'Not downloaded — Listen streams; Manage to save offline'
        : 'Not downloaded — Read book will download it';
    return Semantics(
      label: label,
      child: Tooltip(
        message: label,
        child: CustomPaint(
          size: const Size(28, 28),
          painter: _LocalCopyIconPainter(downloaded: downloaded),
        ),
      ),
    );
  }
}

class _LocalCopyIconPainter extends CustomPainter {
  _LocalCopyIconPainter({required this.downloaded});
  final bool downloaded;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.square
      ..strokeJoin = StrokeJoin.miter;
    final fill = Paint()
      ..color = ink
      ..style = PaintingStyle.fill;

    final w = size.width;
    final h = size.height;
    // Device tray (bottom).
    final tray = Path()
      ..moveTo(w * 0.18, h * 0.62)
      ..lineTo(w * 0.18, h * 0.82)
      ..lineTo(w * 0.82, h * 0.82)
      ..lineTo(w * 0.82, h * 0.62);
    canvas.drawPath(tray, stroke);
    canvas.drawLine(
      Offset(w * 0.12, h * 0.62),
      Offset(w * 0.88, h * 0.62),
      stroke,
    );

    if (downloaded) {
      // Filled mark: heavy check.
      final check = Path()
        ..moveTo(w * 0.28, h * 0.38)
        ..lineTo(w * 0.42, h * 0.52)
        ..lineTo(w * 0.72, h * 0.22);
      canvas.drawPath(
        check,
        Paint()
          ..color = ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.square
          ..strokeJoin = StrokeJoin.miter,
      );
      // Solid corner tick so the “on device” state reads even when dithered.
      canvas.drawRect(
        Rect.fromLTWH(w * 0.70, h * 0.68, w * 0.12, h * 0.12),
        fill,
      );
    } else {
      // Down arrow into the tray.
      canvas.drawLine(
        Offset(w * 0.5, h * 0.18),
        Offset(w * 0.5, h * 0.48),
        stroke,
      );
      final head = Path()
        ..moveTo(w * 0.34, h * 0.38)
        ..lineTo(w * 0.5, h * 0.52)
        ..lineTo(w * 0.66, h * 0.38);
      canvas.drawPath(head, stroke);
    }
  }

  @override
  bool shouldRepaint(covariant _LocalCopyIconPainter oldDelegate) =>
      oldDelegate.downloaded != downloaded;
}

class ProgressDialog extends StatefulWidget {
  const ProgressDialog({super.key, required this.book});
  final Book book;
  @override
  State<ProgressDialog> createState() => _ProgressDialogState();
}

class _ProgressDialogState extends State<ProgressDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _pages;
  @override
  void initState() {
    super.initState();
    _pages = TextEditingController(text: '${widget.book.pagesRead}');
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Record your progress'),
    content: Form(
      key: _form,
      child: TextFormField(
        controller: _pages,
        keyboardType: TextInputType.number,
        style: const TextStyle(fontSize: 18, color: ink),
        decoration: InputDecoration(
          labelText: 'Pages read (0–${widget.book.totalPages})',
        ),
        validator: (value) {
          final pages = int.tryParse(value ?? '');
          return pages == null || pages < 0 || pages > widget.book.totalPages!
              ? 'Enter a page within the book’s page count.'
              : null;
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate()) {
            Navigator.pop(context, int.parse(_pages.text));
          }
        },
        child: const Text('Save'),
      ),
    ],
  );
}
