import 'dart:io';

import 'package:hollin_server/config/env.dart';
import 'package:hollin_server/db/database_service.dart';
import 'package:hollin_server/db/migration_runner.dart';

/// Versioned MySQL migration CLI for Hollin backend.
///
/// Usage (from `d:\create\visual\server`):
///   dart run bin/migrate.dart --status
///   dart run bin/migrate.dart --dry-run
///   dart run bin/migrate.dart --apply
///   dart run bin/migrate.dart --apply --migrate-json
Future<void> main(List<String> args) async {
  final flags = args.toSet();
  final statusOnly = flags.contains('--status');
  final dryRun = flags.contains('--dry-run');
  final apply = flags.contains('--apply');
  final migrateJson = flags.contains('--migrate-json');

  if (!statusOnly && !dryRun && !apply && !migrateJson) {
    stdout.writeln(
      'Usage: dart run bin/migrate.dart [--status | --dry-run | --apply] [--migrate-json]',
    );
    exit(64);
  }

  final env = ServerEnv.load();
  final db = DatabaseService.fromEnv(env);
  final migrationsDir = Directory(
    '${env.serverDir.path}${Platform.pathSeparator}database${Platform.pathSeparator}migrations',
  );
  final runner = MigrationRunner(
    db: db,
    migrationsDir: migrationsDir,
    dbName: env.dbName,
  );

  try {
    final health = await db.checkHealth();
    if (!health.ok) {
      stderr.writeln('ERROR: Database unavailable (${health.message}).');
      exit(1);
    }
    stdout.writeln(
      'Connected to MySQL (${health.latencyMs}ms). Migrations dir: ${migrationsDir.path}',
    );

    if (statusOnly) {
      final applied = await runner.listAppliedMigrations();
      stdout.writeln('\nApplied migrations (${applied.length}):');
      for (final m in applied) {
        stdout.writeln('  - ${m['version']} ${m['name']} (${m['appliedAt']})');
      }
      final counts = await runner.fetchTableRowCounts();
      stdout.writeln('\nTables (${counts.length}):');
      counts.forEach((k, v) => stdout.writeln('  - $k: $v rows'));
      return;
    }

    if (apply || dryRun) {
      final result = await runner.applyPending(dryRun: dryRun);
      stdout.writeln(
        '\nMigrations ${dryRun ? "(dry-run)" : "applied"}: ${result.applied.length}, skipped: ${result.skipped.length}',
      );
      for (final a in result.applied) {
        stdout.writeln('  [+] $a');
      }
      for (final s in result.skipped) {
        stdout.writeln('  [=] $s');
      }
      for (final n in result.notes) {
        stdout.writeln('  [*] $n');
      }
    }

    if (migrateJson) {
      final jsonNotes = await runner.migrateExistingJsonData(
        serverDir: env.serverDir,
        dryRun: dryRun,
      );
      stdout.writeln('\nJSON data migration ${dryRun ? "(dry-run)" : "complete"}:');
      for (final n in jsonNotes) {
        stdout.writeln('  [*] $n');
      }
    }
  } finally {
    await db.close();
  }
}
