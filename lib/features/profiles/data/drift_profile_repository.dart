import 'package:drift/drift.dart';
import 'package:nini_hub/core/database/app_database.dart';
import 'package:nini_hub/features/profiles/data/profile_mapper.dart';
import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:nini_hub/features/profiles/domain/profile_ports.dart';
import 'package:nini_hub/features/profiles/domain/profile_provider.dart';

final class DriftProfileRepository implements ProfileRepository {
  const DriftProfileRepository(this._database);

  final AppDatabase _database;

  @override
  Future<List<Profile>> listAll() async {
    final rows =
        await (_database.select(_database.cliProfiles)..orderBy([
              (row) => OrderingTerm.desc(row.isFavorite),
              (row) => OrderingTerm.asc(row.toolKey),
              (row) => OrderingTerm.asc(row.displayName),
            ]))
            .get();
    return rows
        .where((profile) {
          final provider = profileProviderOrNull(profile.toolKey);
          return provider?.showsProfileSource(profile.profileSource) ?? false;
        })
        .map(ProfileMapper.fromRow)
        .toList(growable: false);
  }

  @override
  Future<Profile?> findById(String profileId) async {
    final row = await (_database.select(
      _database.cliProfiles,
    )..where((item) => item.id.equals(profileId))).getSingleOrNull();
    return row == null ? null : ProfileMapper.fromRow(row);
  }

  @override
  Future<void> saveDisplayData({
    required String profileId,
    required String displayName,
    required bool isFavorite,
  }) =>
      (_database.update(
        _database.cliProfiles,
      )..where((row) => row.id.equals(profileId))).write(
        CliProfilesCompanion(
          displayName: Value(displayName),
          isFavorite: Value(isFavorite),
        ),
      );
}
