import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

const _categories = <String>[
  '🏥 全部醫療院所',
  '🏥 家醫科',
  '🩺 內科',
  '🔪 外科',
  '🍼 小兒科',
  '👶 婦產科',
  '👂 耳鼻喉科',
  '👁️ 眼科',
  '✨ 皮膚科',
  '🦴 骨科',
  '💪 復健科',
  '🦷 牙科',
  '🌿 中醫科',
  '🧠 精神/身心科',
  '💊 藥局',
];
const _specialties = <String, String>{
  '🏥 家醫科': 'family_medicine|general_practice',
  '🩺 內科': 'internal_medicine|cardiology|gastroenterology|pulmonology',
  '🔪 外科': 'surgery|general_surgery',
  '🍼 小兒科': 'paediatrics|pediatrics',
  '👶 婦產科': 'gynaecology|gynecology|obstetrics',
  '👂 耳鼻喉科': 'otorhinolaryngology|otolaryngology',
  '👁️ 眼科': 'ophthalmology',
  '✨ 皮膚科': 'dermatology',
  '🦴 骨科': 'orthopaedics|orthopedics',
  '💪 復健科': 'physiotherapy|rehabilitation',
  '🧠 精神/身心科': 'psychiatry|psychotherapy|psychology',
  '🌿 中醫科': 'acupuncture|traditional_chinese_medicine',
};

class NearbyMedicalPlacesScreen extends StatefulWidget {
  const NearbyMedicalPlacesScreen({super.key});
  @override
  State<NearbyMedicalPlacesScreen> createState() =>
      _NearbyMedicalPlacesScreenState();
}

class _NearbyMedicalPlacesScreenState extends State<NearbyMedicalPlacesScreen> {
  String _city = '嘉義縣';
  String _category = _categories.first;
  static const double _fallbackLatitude = 23.4518;
  static const double _fallbackLongitude = 120.2555;
  double _lat = _fallbackLatitude;
  double _lon = _fallbackLongitude;
  String _location = '預設搜尋位置（嘉義縣）';
  bool _loading = false;
  bool _locating = false;
  String? _error;
  List<Map<String, dynamic>> _places = const [];
  String _dataSource = 'OpenStreetMap';

  @override
  void initState() {
    super.initState();
    _locateAndSearch();
  }

  Future<void> _locateAndSearch() async {
    setState(() {
      _locating = true;
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled())
        throw Exception('定位服務未開啟，將使用所選城市搜尋。');
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied)
        permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever)
        throw Exception('未取得定位權限，將使用所選城市搜尋。');
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );
      if (!mounted) return;
      setState(() {
        _lat = p.latitude;
        _lon = p.longitude;
        _location = '目前位置';
        _error = null;
      });
    } catch (e) {
      if (mounted)
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
        });
    } finally {
      if (mounted)
        setState(() {
          _locating = false;
        });
    }
    await _search();
  }

  Future<void> _searchGooglePlaces(String apiKey) async {
    try {
      final cleanCategory = _category
          .replaceAll(RegExp(r'[^\u4e00-\u9fa5]'), '')
          .trim();
      final queryText = cleanCategory == '全部醫療院所'
          ? '醫療院所 診所 醫院'
          : cleanCategory;
      final response = await http
          .post(
            Uri.parse('https://places.googleapis.com/v1/places:searchText'),
            headers: {
              'Content-Type': 'application/json',
              'X-Goog-Api-Key': apiKey,
              'X-Goog-Language-Code': 'zh-TW',
              'X-Goog-FieldMask': 'places.id,places.displayName,places.formattedAddress,places.location,places.rating,places.userRatingCount,places.nationalPhoneNumber,places.currentOpeningHours.openNow,places.types',
            },
            body: jsonEncode({
              'textQuery': queryText,
              'maxResultCount': 20,
              'locationBias': {
                'circle': {
                  'center': {'latitude': _lat, 'longitude': _lon},
                  'radius': 15000,
                },
              },
            }),
          )
          .timeout(const Duration(seconds: 30));
      final payload = jsonDecode(response.body);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final message = payload is Map<String, dynamic>
            ? (payload['error']?['message'] as String? ?? response.body)
            : response.body;
        throw Exception(
          'Google Places API ' +
              response.statusCode.toString() +
              '：' +
              message.toString(),
        );
      }
      final rawPlaces = payload is Map<String, dynamic>
          ? payload['places'] as List<dynamic>? ?? const []
          : const <dynamic>[];
      final places =
          rawPlaces
              .whereType<Map<String, dynamic>>()
              .map(_normalizeGooglePlace)
              .where((place) => place['lat'] != null && place['lon'] != null)
              .where((place) {
                final name = (place['tags'] as Map)['name']?.toString() ?? '';
                return !name.contains('AED') && !name.contains('急救箱');
              })
              .toList()
            ..sort((a, b) => _distance(a).compareTo(_distance(b)));
      if (!mounted) return;
      setState(() {
        _places = places;
        _loading = false;
        _dataSource = 'Google Places';
        _error = places.isEmpty ? '附近沒有找到符合「' + _category + '」的院所。' : null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _dataSource = 'Google Places';
        _error =
            'Google Places 搜尋失敗：' +
            error.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Map<String, dynamic> _normalizeGooglePlace(Map<String, dynamic> place) {
    final displayName = place['displayName'];
    final location = place['location'];
    final hours = place['currentOpeningHours'];
    final types = place['types'] as List<dynamic>? ?? const [];
    final typeNames = types.map((type) => type.toString()).toSet();
    final kind = typeNames.contains('hospital')
        ? 'hospital'
        : typeNames.contains('pharmacy')
        ? 'pharmacy'
        : typeNames.contains('dentist')
        ? 'dentist'
        : typeNames.contains('medical_clinic')
        ? 'clinic'
        : 'doctors';
    final name = displayName is Map<String, dynamic>
        ? displayName['text']?.toString() ?? '未提供名稱'
        : '未提供名稱';
    return {
      'lat': location is Map ? location['latitude'] : null,
      'lon': location is Map ? location['longitude'] : null,
      'tags': {
        'name': name,
        'amenity': kind,
        'addr:full': place['formattedAddress']?.toString() ?? '暫無地址資料',
        'phone': place['nationalPhoneNumber']?.toString(),
        'rating': place['rating'],
        'ratingCount': place['userRatingCount'],
        'openNow': hours is Map ? hours['openNow'] : null,
      },
    };
  }

  String _filter() {
    if (_category == _categories.first)
      return '["amenity"~"^(hospital|clinic|doctors|dentist|pharmacy)\$"]';
    if (_category == '💊 藥局') return '["amenity"="pharmacy"]';
    if (_category == '🦷 牙科') return '["amenity"="dentist"]';
    final specialty = _specialties[_category];
    return specialty == null
        ? '["amenity"~"^(clinic|doctors|hospital)\$"]'
        : '["healthcare:speciality"~"' + specialty + '"]';
  }

  Future<void> _search() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _places = const [];
      _error = null;
    });
    var apiKey = '';
    try {
      if (!dotenv.isInitialized) await dotenv.load(fileName: '.env');
      apiKey = dotenv.env['GOOGLE_PLACES_API_KEY']?.trim() ?? '';
    } catch (_) {
      // .env 尚未設定時使用免金鑰的 OpenStreetMap 搜尋。
    }
    if (apiKey.isNotEmpty) {
      await _searchGooglePlaces(apiKey);
      return;
    }
    setState(() {
      _dataSource = 'OpenStreetMap';
    });
    const radius = 15000;
    final filter = _filter();
    final query =
        '[out:json][timeout:25];(node(around:$radius,$_lat,$_lon)$filter;way(around:$radius,$_lat,$_lon)$filter;relation(around:$radius,$_lat,$_lon)$filter;);out center tags;';
    try {
      final response = await http
          .post(
            Uri.parse('https://overpass-api.de/api/interpreter'),
            headers: const {
              'Content-Type': 'application/x-www-form-urlencoded',
            },
            body: {'data': query},
          )
          .timeout(const Duration(seconds: 35));
      if (response.statusCode != 200)
        throw Exception(
          '院所資料服務暫時無法使用 (' + response.statusCode.toString() + ')',
        );
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final list =
          (data['elements'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>()
              .where((e) => e['tags'] is Map)
              .toList()
            ..sort((a, b) => _distance(a).compareTo(_distance(b)));
      if (!mounted) return;
      setState(() {
        _places = list;
        _loading = false;
        if (list.isEmpty) _error = '附近沒有找到符合「' + _category + '」的院所資料。';
      });
    } catch (e) {
      if (mounted)
        setState(() {
          _loading = false;
          _error = '搜尋失敗：' + e.toString().replaceFirst('Exception: ', '');
        });
    }
  }

  (double, double) _coordinates(Map<String, dynamic> item) {
    final center = item['center'];
    final lat = item['lat'] ?? (center is Map ? center['lat'] : null);
    final lon = item['lon'] ?? (center is Map ? center['lon'] : null);
    return (
      (lat as num?)?.toDouble() ?? _lat,
      (lon as num?)?.toDouble() ?? _lon,
    );
  }

  double _distance(Map<String, dynamic> item) {
    final (lat, lon) = _coordinates(item);
    return Geolocator.distanceBetween(_lat, _lon, lat, lon);
  }

  String _kind(Map tags) =>
      switch ((tags['amenity'] ?? tags['healthcare'] ?? '').toString()) {
        'hospital' => '醫院',
        'clinic' => '診所',
        'doctors' => '醫師診所',
        'dentist' => '牙科',
        'pharmacy' => '藥局',
        _ => '醫療院所',
      };
  String _address(Map tags) {
    final full = tags['addr:full']?.toString();
    if (full != null && full.isNotEmpty) return full;
    final parts = [
      tags['addr:city'],
      tags['addr:district'],
      tags['addr:street'],
      tags['addr:housenumber'],
    ].where((v) => v != null && v.toString().isNotEmpty);
    return parts.isEmpty ? '暫無地址資料' : parts.join();
  }

  Future<void> _openMap(Map<String, dynamic> item) async {
    final (lat, lon) = _coordinates(item);
    final uri = Uri.parse(
      'https://www.google.com/maps/search/?api=1&query=$lat,$lon',
    );
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted)
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('無法開啟地圖應用程式。')));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF7F9FC),
    appBar: AppBar(
      title: const Text('附近醫療院所'),
      backgroundColor: Colors.white,
      foregroundColor: const Color(0xFF163348),
      elevation: 0,
    ),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          '依目前位置搜尋附近診所、醫院與藥局。',
          style: TextStyle(color: Color(0xFF536675)),
        ),
        const SizedBox(height: 18),
        Card(
          color: Colors.white,
          elevation: 0,
          child: ListTile(
            leading: const Icon(Icons.my_location, color: Color(0xFF2878D0)),
            title: Text(_location),
            subtitle: Text(
              '${_lat.toStringAsFixed(4)}, ${_lon.toStringAsFixed(4)}',
            ),
            trailing: IconButton(
              tooltip: '重新取得目前位置',
              onPressed: _locating ? null : _locateAndSearch,
              icon: _locating
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
            ),
          ),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          value: _category,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: '選擇看診科別',
            prefixIcon: const Icon(Icons.medical_services_outlined),
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          ),
          items: _categories
              .map((c) => DropdownMenuItem(value: c, child: Text(c)))
              .toList(),
          onChanged: _loading
              ? null
              : (c) {
                  if (c == null) return;
                  setState(() {
                    _category = c;
                  });
                  _search();
                },
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _loading ? null : _search,
          icon: _loading
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.search),
          label: Text(_loading ? '搜尋中…' : '搜尋附近「' + _category + '」'),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(_error!),
              ),
            ),
          ),
        if (_places.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(
            '資料來源：' + _dataSource,
            style: const TextStyle(color: Colors.black54),
          ),
          const SizedBox(height: 6),
          Text(
            '搜尋結果（' + _places.length.toString() + '）',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          ..._places.map((item) {
            final tags = item['tags'] as Map;
            final name = tags['name']?.toString() ?? '未提供名稱';
            final phone = tags['phone']?.toString();
            final rating = (tags['rating'] as num?)?.toDouble();
            final ratingCount = (tags['ratingCount'] as num?)?.toInt();
            final openNow = tags['openNow'] as bool?;
            return Card(
              color: Colors.white,
              elevation: 0,
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFEAF3FC),
                  child: Icon(
                    Icons.local_hospital_outlined,
                    color: Color(0xFF2878D0),
                  ),
                ),
                title: Text(name),
                subtitle: Text(
                  _kind(tags) +
                      '・' +
                      _address(tags) +
                      (phone == null ? '' : '\n電話：' + phone) +
                      (rating == null
                          ? ''
                          : '\n評分 ' +
                                rating.toStringAsFixed(1) +
                                (ratingCount == null
                                    ? ''
                                    : '（' + ratingCount.toString() + '）')) +
                      (openNow == null
                          ? ''
                          : (openNow ? '\n目前營業中' : '\n目前休息')) +
                      '\n距離 ' +
                      (_distance(item) / 1000).toStringAsFixed(1) +
                      ' 公里',
                ),
                isThreeLine: true,
                trailing: IconButton(
                  tooltip: '在地圖中查看',
                  onPressed: () => _openMap(item),
                  icon: const Icon(Icons.directions_outlined),
                ),
              ),
            );
          }),
        ],
      ],
    ),
  );
}
