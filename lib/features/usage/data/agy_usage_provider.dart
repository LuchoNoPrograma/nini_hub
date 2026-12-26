import 'package:nini_hub/features/profiles/domain/profile.dart';
import 'package:nini_hub/features/usage/domain/usage.dart';
import 'package:nini_hub/features/usage/domain/usage_ports.dart';
import 'package:nini_hub/providers/antigravity/agy_usage_client.dart';

final class AgyUsageProvider implements UsageProvider {
  const AgyUsageProvider(this.client);

  final AgyUsageClient client;

  @override
  Future<UsageSnapshot> refresh(Profile profile) => client.refresh(profile);
}
