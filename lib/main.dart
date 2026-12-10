import 'package:flutter/material.dart';

void main() => runApp(const ObjectLockApp());

class ObjectLockApp extends StatelessWidget {
  const ObjectLockApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'OBJECT LOCK AI',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF20C6C1),
            brightness: Brightness.dark,
          ),
          scaffoldBackgroundColor: const Color(0xFF090B20),
          useMaterial3: true,
        ),
        home: const CameraHomeScreen(),
      );
}

class CameraHomeScreen extends StatelessWidget {
  const CameraHomeScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('OBJECT LOCK AI')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.center_focus_strong, size: 72),
                SizedBox(height: 20),
                Text(
                  'Camera engine is the next implementation step',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
                SizedBox(height: 8),
                Text(
                  'Offline object detection and single-target tracking.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      );
}
