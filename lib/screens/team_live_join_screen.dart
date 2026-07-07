import 'package:flutter/material.dart';

import '../services/team_live_sync_service.dart';
import 'team_live_follower_screen.dart';

class TeamLiveJoinScreen extends StatefulWidget {
  const TeamLiveJoinScreen({super.key});

  @override
  State<TeamLiveJoinScreen> createState() => _TeamLiveJoinScreenState();
}

class _TeamLiveJoinScreenState extends State<TeamLiveJoinScreen> {
  final TeamLiveSyncService _syncService = TeamLiveSyncService();
  final TextEditingController _codeController = TextEditingController();

  bool _joining = false;

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    final rawCode = _codeController.text.trim();

    if (rawCode.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter the Team Live session code.'),
        ),
      );
      return;
    }

    setState(() {
      _joining = true;
    });

    try {
      final session = await _syncService.getSession(rawCode);

      if (!mounted) return;

      if (session == null || !session.isActive) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Team Live session not found or already ended.'),
          ),
        );
        return;
      }

      if (session.songsSnapshot.isEmpty || session.entriesSnapshot.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'This Team Live session has no song snapshot. Start a new Team Live session from the leader phone.',
            ),
          ),
        );
        return;
      }

      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => TeamLiveFollowerScreen(
            sessionCode: session.sessionCode,
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to join Team Live: $error'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _joining = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Join Team Live'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 22, 18, 22),
              child: Column(
                children: [
                  Icon(
                    Icons.groups_2_outlined,
                    size: 56,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Join Team Live',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Enter the session code from the worship leader device. '
                    'Your screen will follow the leader automatically.',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _codeController,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => _join(),
            decoration: const InputDecoration(
              labelText: 'Session Code',
              hintText: 'Example: A7K92Q',
              prefixIcon: Icon(Icons.confirmation_number_outlined),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _joining ? null : _join,
            icon: _joining
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.login),
            label: const Text('Join Team Live'),
          ),
          const SizedBox(height: 18),
          const Card(
            child: ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('No local songs required'),
              subtitle: Text(
                'The leader device sends a live snapshot of the lineup, songs, lyrics, chords, key, and current song.',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
