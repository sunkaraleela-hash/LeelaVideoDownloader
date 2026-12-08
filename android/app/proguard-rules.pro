# yt-dlp Android extracts its bundled Python runtime with Apache Commons
# Compress. ExtraFieldUtils discovers ZIP extra-field types reflectively;
# R8 can otherwise rewrite AsiExtraField into a non-instantiable class,
# crashing release builds during YoutubeDL initialization. Keep only ZIP
# classes so optional 7z/XZ codecs do not become required dependencies.
-keep class org.apache.commons.compress.archivers.zip.** { *; }
