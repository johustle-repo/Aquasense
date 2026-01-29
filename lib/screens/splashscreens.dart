import 'package:flutter/material.dart';
import '../authentications/authgate.dart'; // Ensure this path is correct

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    _navigateToAuthGate();
  }

  // Navigate to AuthGate after a short delay
  _navigateToAuthGate() async {
    await Future.delayed(const Duration(seconds: 2)); // Show splash for 2 seconds

    if (!mounted) return; // Prevent navigation if widget is disposed

    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (context) => const AuthGate()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.blueAccent, // Your app's primary color
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Your App Logo (Replace with Image.asset if you have one)
            // const Icon(
            //   Icons.water_drop, // Placeholder icon
            //   size: 100,
            //   color: Colors.white,
            // ),
            // Example if you have an image asset:
            Container(
              padding: EdgeInsets.all(15),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(30),
                color: Colors.white
                // border: Border.all(color: Colors.blue.shade900, width: 2)
              ),
              child: Image.asset(
                'images/logo-bg.png', // Don't forget pubspec.yaml
                height: 150,
                width: 150,
              ),
            ),

            // const SizedBox(height: 20),
            // const Text(
            //   'Aqua-Sense PH',
            //   style: TextStyle(
            //     color: Colors.white,
            //     fontSize: 30,
            //     fontWeight: FontWeight.bold,
            //   ),
            // ),
            // const SizedBox(height: 10),
            // const Text(
            //   'Monitoring Water Quality',
            //   style: TextStyle(
            //     color: Colors.white70,
            //     fontSize: 16,
            //   ),
            // ),
            const SizedBox(height: 40),
            CircularProgressIndicator(
              valueColor: AlwaysStoppedAnimation<Color>(Colors.blue.shade100),
              strokeWidth: 3,
            ),
          ],
        ),
      ),
    );
  }
}