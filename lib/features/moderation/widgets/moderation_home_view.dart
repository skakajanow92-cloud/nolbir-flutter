import 'package:flutter/material.dart';
import 'pending_verifications_view.dart';

class ModerationHomeView extends StatelessWidget {
  const ModerationHomeView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text("Moderatör Paneli"),
      ),
      body: const PendingVerificationsView(),
    );
  }
}