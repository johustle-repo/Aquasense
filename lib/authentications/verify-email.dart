import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../screens/homescreen.dart';
import 'login.dart'; // Ensure this path is correct

class VerifyEmailScreen extends StatefulWidget {
  const VerifyEmailScreen({super.key});

  @override
  State<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends State<VerifyEmailScreen> {
  bool _isEmailVerified = false;
  Timer? _timer;
  bool _canResendEmail = true; // To prevent spamming resend button
  int _countdown = 60; // Cooldown for resend button in seconds
  bool _isSendingEmail = false; // To show loading state for resend button

  @override
  void initState() {
    super.initState();
    // Check email verification status on init
    _isEmailVerified = FirebaseAuth.instance.currentUser?.emailVerified ?? false;

    if (!_isEmailVerified) {
      sendVerificationEmail(); // Send email immediately if not verified
      _timer = Timer.periodic(
        const Duration(seconds: 3), // Check verification status every 3 seconds
            (_) => checkEmailVerified(),
      );
    }
  }

  Future<void> sendVerificationEmail() async {
    if (!_canResendEmail) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Please wait $_countdown seconds before resending.')),
      );
      return;
    }

    setState(() {
      _isSendingEmail = true;
      var _errorMessage = null; // Clear previous error messages
    });

    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        await user.sendEmailVerification();
        setState(() {
          _canResendEmail = false;
          _countdown = 60; // Reset countdown
        });
        _startResendTimer();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Verification email sent! Please check your inbox.')),
          );
        }
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to send verification email: ${e.message}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('An unexpected error occurred: $e')),
        );
      }
    } finally {
      setState(() {
        _isSendingEmail = false;
      });
    }
  }

  void _startResendTimer() {
    Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_countdown > 0) {
        if(mounted) { // Ensure widget is still mounted
          setState(() {
            _countdown--;
          });
        }
      } else {
        timer.cancel(); // Stop the timer
        if(mounted) { // Ensure widget is still mounted
          setState(() {
            _canResendEmail = true;
          });
        }
      }
    });
  }

  Future<void> checkEmailVerified() async {
    // Reload user to get the latest verification status from Firebase
    await FirebaseAuth.instance.currentUser?.reload();

    // Get the updated user object
    User? user = FirebaseAuth.instance.currentUser;

    if (user != null && user.emailVerified) {
      _timer?.cancel(); // Stop the timer
      if (mounted) {
        // Email is verified, navigate to home screen
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (context) => const HomeScreen()),
        );
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel(); // Cancel timer to prevent memory leaks
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Verify Your Email'),
        backgroundColor: Colors.transparent, // Transparent AppBar
        elevation: 0,
        leading: IconButton( // Custom back button to sign out
          icon: Icon(Icons.arrow_back, color: Colors.blueAccent.shade700),
          onPressed: () async {
            await FirebaseAuth.instance.signOut();
            if (mounted) {
              Navigator.of(context).pushReplacement(
                MaterialPageRoute(builder: (context) => const LoginScreen()),
              );
            }
          },
        ),
        titleTextStyle: Theme.of(context).textTheme.headlineSmall?.copyWith(
          color: Colors.blueAccent.shade700,
          fontWeight: FontWeight.bold,
          fontSize: 20, // Keep consistent with other titles
        ),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 20.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Custom illustration or icon for email verification
              Icon(
                Icons.email_outlined, // More modern email icon
                size: 100,
                color: Colors.blueAccent,
              ),
              const SizedBox(height: 30),
              Text(
                'Verify Your Email Address',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: Colors.blueAccent.shade700,
                  fontSize: 22, // Slightly larger for emphasis
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 15),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10.0),
                child: Text(
                  'A verification email has been sent to ${FirebaseAuth.instance.currentUser?.email ?? 'your email address'}. Please click the link in the email to verify your account and proceed.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: Colors.grey.shade700,
                    fontSize: 16,
                    height: 1.5, // Improve line spacing
                  ),
                ),
              ),
              const SizedBox(height: 40),
              _isSendingEmail
                  ? const CircularProgressIndicator() // Show progress when sending
                  : SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon( // Use ElevatedButton.icon for better visual
                  onPressed: _canResendEmail ? sendVerificationEmail : null,
                  icon: const Icon(Icons.send),
                  label: Text(_canResendEmail ? 'Resend Email' : 'Resend in $_countdown s'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blueAccent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    elevation: 5,
                  ),
                ),
              ),
              const SizedBox(height: 25),
              TextButton(
                onPressed: () async {
                  await FirebaseAuth.instance.signOut();
                  if (mounted) {
                    Navigator.of(context).pushReplacement(
                      MaterialPageRoute(builder: (context) => const LoginScreen()),
                    );
                  }
                },
                child: Text(
                  'Cancel / Use a Different Account', // More descriptive text
                  style: TextStyle(
                    color: Colors.grey.shade600,
                    fontSize: 16,
                    decoration: TextDecoration.underline, // Subtle underline for action
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}