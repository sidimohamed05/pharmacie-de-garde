package mr.dawai.app;

import android.annotation.SuppressLint;
import android.content.Context;
import android.content.Intent;
import android.location.Location;
import android.location.LocationManager;
import android.net.Uri;
import android.os.Build;
import android.os.SystemClock;
import android.provider.Settings;
import androidx.core.location.LocationManagerCompat;
import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;
import com.google.android.gms.location.CurrentLocationRequest;
import com.google.android.gms.location.LocationServices;
import com.google.android.gms.location.Priority;

/**
 * One fresh position for a sale, with whether it is a mock (simulated) one, and the location settings.
 * The permission is asked by the geolocation plugin before (web/src/lib/location.ts).
 */
@CapacitorPlugin(name = "DawaiLocation")
public class SaleLocationPlugin extends Plugin {

    @SuppressLint("MissingPermission")
    @PluginMethod
    public void current(PluginCall call) {
        LocationManager manager = (LocationManager) getContext().getSystemService(Context.LOCATION_SERVICE);
        if (manager == null || !LocationManagerCompat.isLocationEnabled(manager)) {
            call.reject("off", "off");
            return;
        }
        CurrentLocationRequest request = new CurrentLocationRequest.Builder()
            .setPriority(Priority.PRIORITY_HIGH_ACCURACY)
            .setMaxUpdateAgeMillis(0)
            .setDurationMillis(15000)
            .build();
        try {
            LocationServices.getFusedLocationProviderClient(getContext())
                .getCurrentLocation(request, null)
                .addOnSuccessListener(location -> {
                    if (location == null) {
                        call.reject("timeout", "timeout");
                        return;
                    }
                    call.resolve(toResult(location));
                })
                .addOnFailureListener(e -> call.reject("unavailable", "unavailable"));
        } catch (SecurityException e) {
            call.reject("denied", "denied");
        }
    }

    @SuppressWarnings("deprecation")
    private static JSObject toResult(Location location) {
        JSObject result = new JSObject();
        result.put("lat", location.getLatitude());
        result.put("lng", location.getLongitude());
        result.put("accuracy", (double) location.getAccuracy());
        result.put("ageMs", Math.max(0, (SystemClock.elapsedRealtimeNanos() - location.getElapsedRealtimeNanos()) / 1_000_000));
        result.put("mock", Build.VERSION.SDK_INT >= Build.VERSION_CODES.S ? location.isMock() : location.isFromMockProvider());
        return result;
    }

    @PluginMethod
    public void openSettings(PluginCall call) {
        Intent intent = Boolean.TRUE.equals(call.getBoolean("app", false))
            ? new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", getContext().getPackageName(), null))
            : new Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS);
        getActivity().startActivity(intent);
        call.resolve();
    }
}
