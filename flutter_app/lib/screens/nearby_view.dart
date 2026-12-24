import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/tr.dart';
import '../services/bookstore_service.dart';
import '../services/connection.dart';
import '../widgets/offline_notice.dart';
import '../widgets/pill_tab_bar.dart';
import '../widgets/search_field.dart';
import '../widgets/store_tile.dart';

/// Map + list of bookstores and libraries near you. Used two ways:
/// - as the Nearby tab (no book; [opened] makes it wait until you open the
///   tab, so the app doesn't ask for your location at launch), and
/// - from a book page (with a book, so chains get a "Check stock" button).
class NearbyView extends StatefulWidget {
  const NearbyView({
    this.title,
    this.author = '',
    this.isbn,
    this.opened,
    super.key,
  });

  /// The book you're looking for, or null in the Nearby tab.
  final String? title;
  final String author;
  final String? isbn;

  /// Ticks when the Nearby tab is opened. null = load right away.
  final ValueListenable<int>? opened;

  @override
  State<NearbyView> createState() => _NearbyViewState();
}

class _NearbyViewState extends State<NearbyView> {
  final _service = BookstoreService();
  GoogleMapController? _map;

  final _area = TextEditingController();
  bool _started = false;

  /// The center of the search: you, or the place you typed.
  LatLng? _me;

  /// The place you typed, or null when using your own location.
  String? _areaName;
  List<Bookstore> _stores = [];

  /// Which places to show: 'all', 'bookstore' or 'library'.
  String _filter = 'all';

  List<Bookstore> get _shown => _filter == 'all'
      ? _stores
      : _stores.where((s) => s.kind == _filter).toList();
  String? _selectedId;
  bool _loading = false;
  LocationProblem? _problem;
  String? _error;
  bool _offline = false; // _error is about the connection

  /// Miles for phones set to the US, km elsewhere (Canada).
  bool get _miles =>
      WidgetsBinding.instance.platformDispatcher.locale.countryCode == 'US';

  /// ISBN finds the exact book on store sites; title + author otherwise.
  String? get _query {
    final title = widget.title;
    if (title == null) return null;
    final code = widget.isbn?.replaceAll(RegExp(r'[^0-9Xx]'), '') ?? '';
    if (code.length == 10 || code.length == 13) return code;
    return '$title ${widget.author}'.trim();
  }

  @override
  void initState() {
    super.initState();
    Connection.offline.addListener(_onConnection);
    if (widget.opened == null) {
      _start();
    } else {
      widget.opened!.addListener(_start);
    }
  }

  @override
  void dispose() {
    widget.opened?.removeListener(_start);
    Connection.offline.removeListener(_onConnection);
    _area.dispose();
    _map?.dispose();
    super.dispose();
  }

  /// Back online while the offline page is showing: try again.
  void _onConnection() {
    if (!Connection.offline.value && _offline && _error != null) _load();
  }

  /// First time only: find you and the stores around you.
  void _start() {
    if (_started) return;
    _started = true;
    _load();
  }

  /// Your own location (asks for permission the first time).
  Future<void> _load() => _run(() async {
    final position = await _service.currentPosition();
    return (LatLng(position.latitude, position.longitude), null);
  });

  /// A city, address or ZIP code you typed instead of sharing location.
  Future<void> _searchArea(String text) async {
    final place = text.trim();
    if (place.isEmpty) return;
    await _run(() async {
      List<Location> found;
      try {
        found = await Geocoding().locationFromAddress(place);
      } catch (_) {
        throw const _NotFound(); // the phone's geocoder had no match
      }
      if (found.isEmpty) throw const _NotFound();
      return (LatLng(found.first.latitude, found.first.longitude), place);
    });
  }

  /// Finds the center ([where]) and loads the places around it.
  Future<void> _run(Future<(LatLng, String?)> Function() where) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await Connection.check();
      final (center, name) = await where();
      final stores = await _service.nearby(center.latitude, center.longitude);
      if (!mounted) return;
      setState(() {
        _me = center;
        _areaName = name;
        _stores = stores;
        _selectedId = null;
        _problem = null;
      });
      if (name == null) _area.clear();
      _fitMap();
    } on LocationProblem catch (problem) {
      if (mounted) setState(() => _problem = problem);
    } on _NotFound {
      // Keep what's on screen and say so.
      if (mounted) {
        _snack(
          tr(context, "Couldn't find that place. Try a city or ZIP code."),
        );
      }
    } catch (error) {
      if (!mounted) return;
      if (_me != null || _problem != null) {
        _snack('${tr(context, 'Something went wrong:')} $error');
      } else {
        setState(() {
          _offline = Connection.isProblem(error);
          _error = '$error';
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Zooms so you and the closest stores are all on the map.
  void _fitMap() {
    final map = _map;
    final me = _me;
    if (map == null || me == null) return;
    final points = [me, for (final s in _shown.take(6)) LatLng(s.lat, s.lng)];
    if (points.length == 1) {
      map.animateCamera(CameraUpdate.newLatLngZoom(me, 13));
      return;
    }
    var south = me.latitude, north = me.latitude;
    var west = me.longitude, east = me.longitude;
    for (final p in points) {
      if (p.latitude < south) south = p.latitude;
      if (p.latitude > north) north = p.latitude;
      if (p.longitude < west) west = p.longitude;
      if (p.longitude > east) east = p.longitude;
    }
    map.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(south, west),
          northeast: LatLng(north, east),
        ),
        48,
      ),
    );
  }

  void _select(Bookstore store) {
    setState(() => _selectedId = store.id);
    _map?.animateCamera(CameraUpdate.newLatLng(LatLng(store.lat, store.lng)));
    _map?.showMarkerInfoWindow(MarkerId(store.id));
  }

  /// Directions: Apple Maps on iPhone, Google Maps everywhere else.
  Uri _directions(Bookstore store) {
    if (!kIsWeb && Platform.isIOS) {
      return Uri.https('maps.apple.com', '/', {
        'q': store.name,
        'daddr': '${store.lat},${store.lng}',
      });
    }
    return store.mapsUrl.isNotEmpty
        ? Uri.parse(store.mapsUrl)
        : Uri.https('www.google.com', '/maps/search/', {
            'api': '1',
            'query': '${store.lat},${store.lng}',
          });
  }

  Future<void> _open(Uri url) async {
    final opened = await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(tr(context, 'Could not open the link.'))),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_me == null &&
        _problem == null &&
        _error == null &&
        (_loading || !_started)) {
      return const Center(child: CircularProgressIndicator());
    }
    final problem = _problem;
    if (problem == null && _error != null && _offline) {
      return OfflineView(
        message: tr(
          context,
          'The map needs the internet to find bookstores and libraries.',
        ),
        onRetry: _load,
      );
    }
    if (problem != null || _error != null) return _problemView(problem);
    final me = _me!;
    final query = _query;
    return Column(
      children: [
        SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.38,
          child: GoogleMap(
            initialCameraPosition: CameraPosition(target: me, zoom: 13),
            // The map keeps every drag for itself, so panning right
            // doesn't trigger swipe-back.
            gestureRecognizers: {
              Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
            },
            // Your blue dot + "go to me" button, only when the search
            // is around you (not around a place you typed).
            myLocationEnabled: _areaName == null,
            myLocationButtonEnabled: _areaName == null,
            onMapCreated: (controller) {
              _map = controller;
              _fitMap();
            },
            markers: {
              for (final s in _shown)
                Marker(
                  markerId: MarkerId(s.id),
                  position: LatLng(s.lat, s.lng),
                  // Red pins = bookstores, blue pins = libraries.
                  icon: s.isLibrary
                      ? BitmapDescriptor.defaultMarkerWithHue(
                          BitmapDescriptor.hueAzure,
                        )
                      : BitmapDescriptor.defaultMarker,
                  infoWindow: InfoWindow(title: s.name),
                  onTap: () => setState(() => _selectedId = s.id),
                ),
            },
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () =>
                _areaName == null ? _load() : _searchArea(_areaName!),
            child: ListView(
              padding: withTabBarSpace(
                context,
                const EdgeInsets.fromLTRB(16, 12, 16, 24),
              ),
              children: [
                _areaField(),
                if (_loading) const LinearProgressIndicator(),
                if (_areaName != null)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          trf(context, 'Near {place}', {'place': _areaName!}),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _loading ? null : _load,
                        icon: const Icon(Icons.my_location, size: 18),
                        label: Text(tr(context, 'Use my location')),
                      ),
                    ],
                  ),
                const SizedBox(height: 12),
                Text(
                  query == null
                      ? tr(context, 'Bookstores and libraries near you')
                      : trf(context, 'Looking for {title}', {
                          'title': widget.title!,
                        }),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final (value, label) in [
                      ('all', 'All'),
                      ('bookstore', 'Bookstores'),
                      ('library', 'Libraries'),
                    ])
                      ChoiceChip(
                        label: Text(tr(context, label)),
                        selected: _filter == value,
                        onSelected: (_) {
                          setState(() => _filter = value);
                          _fitMap();
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_shown.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Text(
                      tr(context, 'Nothing found nearby.'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                for (final store in _shown)
                  StoreTile(
                    store: store,
                    distance: store.distanceLabel(_miles),
                    selected: store.id == _selectedId,
                    directionsUrl: _directions(store),
                    stockUrl: query == null
                        ? null
                        : BookstoreService.stockLink(store, query),
                    onTap: () => _select(store),
                    onOpen: _open,
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// "City, address or ZIP code" box, for anyone who'd rather not share
  /// their location (or wants to look somewhere else).
  Widget _areaField() => SearchField(
    controller: _area,
    hintText: tr(context, 'City, address or ZIP code'),
    prefixIcon: Icons.location_on_outlined,
    onSearch: _searchArea,
  );

  Widget _problemView(LocationProblem? problem) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.location_off_outlined, size: 40),
            const SizedBox(height: 12),
            Text(
              problem != null
                  ? tr(context, problem.message)
                  : '${tr(context, 'Something went wrong:')} $_error',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            Text(
              tr(context, 'Or search an area instead:'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            _areaField(),
            if (_loading) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              alignment: WrapAlignment.center,
              children: [
                if (problem?.canOpenSettings ?? false)
                  OutlinedButton(
                    onPressed: Geolocator.openAppSettings,
                    child: Text(tr(context, 'Open Settings')),
                  ),
                OutlinedButton(
                  onPressed: _load,
                  child: Text(tr(context, 'Use my location')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The place you typed wasn't found.
class _NotFound implements Exception {
  const _NotFound();
}
