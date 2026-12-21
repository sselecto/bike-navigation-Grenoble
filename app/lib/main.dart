import 'package:bike_navigation/notifiers/notifier.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'pages/map_page.dart';

void main() async {
  runApp(
    ChangeNotifierProvider(
      create: (_) => Notifier(),
      child: const MyApp(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xFF173F5F),
      brightness: Brightness.light,
    ).copyWith(
      secondary: const Color(0xFFFF9811),
      surface: const Color(0xFFF7F9FA),
    );
    return MaterialApp(
      title: 'Navigation à vélo',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: colors,
        useMaterial3: true,
        scaffoldBackgroundColor: colors.surface,
        appBarTheme: AppBarTheme(
          backgroundColor: colors.surface,
          foregroundColor: colors.onSurface,
        ),
      ),
      home: const MapPage(),
    );
  }
}
