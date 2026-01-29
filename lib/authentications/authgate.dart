import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:iot_water_filtration/authentications/verify-email.dart';

import '../screens/homescreen.dart';
import 'login.dart';

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        // User is not logged in
        if (!snapshot.hasData) {
          return const LoginScreen();
        }

        // User is logged in
        final user = snapshot.data;
        if (user != null) {
          if (!user.emailVerified) {
            // User is logged in but email is not verified
            return const VerifyEmailScreen();
          } else {
            // User is logged in and email is verified
            return const HomeScreen();
          }
        }

        // Default to login if somehow no user data
        return const LoginScreen();
      },
    );
  }
}