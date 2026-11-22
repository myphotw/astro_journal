import '../data/models/exif_info.dart';
import '../data/models/observation_site.dart';

/// Snapshot of the site explicitly selected or entered for a photo.
class PhotoCaptureLocation {
  const PhotoCaptureLocation({
    this.name,
    this.address,
    this.latitude,
    this.longitude,
  });

  factory PhotoCaptureLocation.fromSite(ObservationSite site) =>
      PhotoCaptureLocation(
        name: site.name,
        address: site.address,
        latitude: site.latitude,
        longitude: site.longitude,
      );

  final String? name;
  final String? address;
  final double? latitude;
  final double? longitude;

  static String? savedName(ExifInfo? exif, String? recordName) =>
      exif?.locationName?.trim().isNotEmpty == true
      ? exif!.locationName
      : recordName;

  static bool hasCoordinates(double? latitude, double? longitude) =>
      latitude != null &&
      longitude != null &&
      latitude.isFinite &&
      longitude.isFinite &&
      latitude.abs() <= 90 &&
      longitude.abs() <= 180;

  ExifInfo applyTo(ExifInfo exif, {required bool addressIsCanonical}) =>
      exif.copyWith(
        locationName: name,
        clearLocationName: name == null,
        address: address,
        clearAddress: address == null,
        addressIsCanonical: addressIsCanonical,
        lat: latitude,
        clearLat: latitude == null,
        lng: longitude,
        clearLng: longitude == null,
      );
}
