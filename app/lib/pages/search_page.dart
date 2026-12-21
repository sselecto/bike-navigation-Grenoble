import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../notifiers/notifier.dart';
import '../services/recent_places_service.dart';

/// Recherche sur demande (compatible avec les règles du service public OSM).
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  final _recentPlacesService = RecentPlacesService();
  List<SelectedPlace> _results = [];
  List<SelectedPlace> _recentPlaces = [];
  bool _searching = false;
  bool _hasSearched = false;
  String? _searchError;

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    final recent = await _recentPlacesService.getRecent();
    if (mounted) setState(() => _recentPlaces = recent);
  }

  void _onChanged(String value) {
    setState(() {
      _results = [];
      _hasSearched = false;
      _searchError = null;
    });
  }

  Future<void> _search() async {
    if (_controller.text.trim().length < 2) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _searching = true;
      _hasSearched = true;
      _searchError = null;
    });
    final notifier = context.read<Notifier>();
    final results = await notifier.searchPlaces(_controller.text);
    if (mounted) {
      setState(() {
        _results = results;
        _searchError = notifier.searchError;
        _searching = false;
      });
    }
  }

  Future<void> _select(SelectedPlace place) async {
    await _recentPlacesService.addRecent(place);
    if (mounted) Navigator.pop(context, place);
  }

  String? _distanceLabel(SelectedPlace place, LatLng? origin) {
    if (origin == null) return null;
    final meters = const Distance()
        .as(LengthUnit.Meter, origin, LatLng(place.lat, place.lng));
    return meters >= 1000
        ? '${(meters / 1000).toStringAsFixed(1)} km'
        : '${meters.round()} m';
  }

  @override
  Widget build(BuildContext context) {
    final notifier = context.watch<Notifier>();
    final recent = _controller.text.isEmpty;
    return Scaffold(
      appBar: AppBar(
          title: TextField(
        controller: _controller,
        focusNode: _focusNode,
        autofocus: true,
        textInputAction: TextInputAction.search,
        onChanged: _onChanged,
        onSubmitted: (_) => _search(),
        decoration: InputDecoration(
          hintText: 'Rechercher une destination',
          border: InputBorder.none,
          suffixIcon: _controller.text.isEmpty
              ? null
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _controller.clear();
                        _onChanged('');
                      }),
                  IconButton(
                      icon: const Icon(Icons.search), onPressed: _search),
                ]),
        ),
      )),
      body: _searching
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 14),
                  Text('Recherche des adresses…'),
                ],
              ),
            )
          : recent
              ? _recentPlaces.isEmpty
                  ? const Center(
                      child: Text(
                          'Saisissez une destination puis appuyez sur la loupe'))
                  : _buildList(
                      _recentPlaces, notifier.userLocation, Icons.history)
              : _results.isEmpty
                  ? _buildSearchMessage()
                  : _buildList(
                      _results, notifier.userLocation, Icons.place_outlined),
    );
  }

  Widget _buildSearchMessage() {
    if (!_hasSearched) {
      return const Center(
        child: Text(
            'Saisissez une rue, un numéro ou un lieu puis lancez la recherche.'),
      );
    }
    final error = _searchError;
    if (error == null) {
      return const Center(
          child: Text('Aucun résultat. Essayez un nom de rue et une commune.'));
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_outlined, size: 36),
            const SizedBox(height: 12),
            Text(error, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: _search,
              icon: const Icon(Icons.refresh),
              label: const Text('Réessayer'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(
          List<SelectedPlace> places, LatLng? origin, IconData icon) =>
      ListView.builder(
        itemCount: places.length,
        itemBuilder: (context, index) {
          final place = places[index];
          final distance = _distanceLabel(place, origin);
          return ListTile(
              leading: Icon(icon),
              title: Text(
                place.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: distance == null ? null : Text(distance),
              onTap: () => _select(place));
        },
      );
}
