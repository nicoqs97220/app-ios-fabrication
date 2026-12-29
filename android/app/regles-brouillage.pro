# Tout le code de NicosS est renommé. Les bibliothèques (caméra, visages) apportent leurs propres règles.
-repackageclasses ''
-allowaccessmodification
-renamesourcefileattribute x
-keepattributes SourceFile,LineNumberTable
# Messages internes retirés de la version des clients (les alertes et les erreurs restent).
-assumenosideeffects class android.util.Log { public static int v(...); public static int d(...); public static int i(...); }
