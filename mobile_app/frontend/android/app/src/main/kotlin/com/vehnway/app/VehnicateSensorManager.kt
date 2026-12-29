package com.vehnway.app

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager as AndroidSensorManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.Looper
import android.os.SystemClock
import androidx.core.app.ActivityCompat
import com.google.android.gms.location.*
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * Manages sensor acquisition and coordinate conversion.
 * Collects data from accelerometer, linear accelerometer, gyroscope, and GPS,
 * emitting them as separate maps.
 */
class VehnicateSensorManager(
    private val context: Context,
    private val onDataCallback: (Map<String, Any>) -> Unit
) : SensorEventListener {

    private val sensorManager: AndroidSensorManager =
        context.getSystemService(Context.SENSOR_SERVICE) as AndroidSensorManager

    // Location services
    private val fusedLocationClient: FusedLocationProviderClient =
        LocationServices.getFusedLocationProviderClient(context)
    
    private val locationCallback = object : LocationCallback() {
        override fun onLocationResult(locationResult: LocationResult) {
            locationResult.locations.forEach { offer(it, fromChip = false) }
        }
    }

    // Google's fused location can quietly slow to one fix every few seconds,
    // and smooths the speed. The GPS chip itself keeps giving one a second
    // under open sky, with a speed it measures directly. The app listens to
    // both, and GpsFixPicker makes one steady stream out of them.
    private val locationManager: LocationManager? =
        context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager

    // Written out in full: before Android 11 the system calls all of these,
    // and a lambda would crash when location is switched off.
    private val gpsListener = object : LocationListener {
        override fun onLocationChanged(location: Location) = offer(location, fromChip = true)
        override fun onProviderEnabled(provider: String) {}
        override fun onProviderDisabled(provider: String) {}
        @Deprecated("Only called before Android 10")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
    }

    // Fixes arrive on the main thread, the overdue check runs on imuExecutor.
    private val picker = GpsFixPicker()
    private var gpsOverdueTask: ScheduledFuture<*>? = null

    /** Sends a fix on as soon as it arrives, rather than at the next tick. */
    private fun offer(location: Location, fromChip: Boolean) {
        val ageNs = SystemClock.elapsedRealtimeNanos() - location.elapsedRealtimeNanos
        // The phone may first hand over where it was before the trip.
        if (ageNs > MAX_FIX_AGE_NS) return
        val fix = GpsFix(
            timeNs = location.elapsedRealtimeNanos,
            latitude = location.latitude,
            longitude = location.longitude,
            speed = if (location.hasSpeed()) location.speed else null,
            bearing = if (location.hasBearing()) location.bearing else null,
            accuracyM = if (location.hasAccuracy()) location.accuracy else null,
            fromChip = fromChip
        )
        synchronized(picker) {
            if (isRunning) picker.offer(fix)?.let { emit(it) }
        }
    }

    private fun emitOverdue() {
        synchronized(picker) {
            if (isRunning) picker.tick(SystemClock.elapsedRealtimeNanos())?.let { emit(it) }
        }
    }

    private fun emit(fix: PickedFix) {
        val ageMs = (SystemClock.elapsedRealtimeNanos() - fix.timeNs) / 1_000_000
        onDataCallback(
            mapOf(
                "type" to "gps",
                // When the position was measured, not when it is sent, so the
                // spacing between fixes is real.
                "timestamp" to System.currentTimeMillis() - ageMs,
                "latitude" to fix.latitude,
                "longitude" to fix.longitude,
                "speed" to fix.speed,
                "bearing" to fix.bearing,
                // These two are only for the distance shown while recording.
                "speedMeasured" to fix.speedMeasured
            ) + listOfNotNull(fix.accuracyM?.let { "accuracy" to it })
        )
    }

    // Sensors
    private val accelerometer: Sensor? = sensorManager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
    private val linearAcceleration: Sensor? = sensorManager.getDefaultSensor(Sensor.TYPE_LINEAR_ACCELERATION)
    private val gyroscope: Sensor? = sensorManager.getDefaultSensor(Sensor.TYPE_GYROSCOPE)

    // Latest sensor values
    @Volatile
    private var ax = 0f
    @Volatile
    private var ay = 0f
    @Volatile
    private var az = 0f
    
    @Volatile
    private var Ax = 0f
    @Volatile
    private var Ay = 0f
    @Volatile
    private var Az = 0f
    
    @Volatile
    private var Gx = 0f
    @Volatile
    private var Gy = 0f
    @Volatile
    private var Gz = 0f

    @Volatile
    private var latestSensorTimestampNs = 0L

    @Volatile
    private var isRunning = false
    private val imuExecutor: ScheduledExecutorService =
        Executors.newSingleThreadScheduledExecutor()
    private val IMU_INTERVAL_MS = 20L // Fixed output rate: 50 Hz
    private val GPS_INTERVAL_MS = 1000L // Asked of both location sources
    private val GPS_CHECK_MS = 200L // How often to look for an overdue fix
    private val MAX_FIX_AGE_NS = 5_000_000_000L

    /**
     * Starts listening to all sensors and location updates.
     */
    fun startSensors() {
        if (isRunning) return
        
        // Start IMU sensors
        accelerometer?.let {
            sensorManager.registerListener(this, it, 20000, 0)
        }
        
        linearAcceleration?.let {
            sensorManager.registerListener(this, it, 20000, 0)
        }
        
        gyroscope?.let {
            sensorManager.registerListener(this, it, 20000, 0)
        }
        
        isRunning = true
        // Start location updates if permission granted
        startLocationUpdates()

        imuExecutor.scheduleAtFixedRate(
            { processAndSendData() },
            0L,
            IMU_INTERVAL_MS,
            TimeUnit.MILLISECONDS
        )
        gpsOverdueTask = imuExecutor.scheduleAtFixedRate(
            { emitOverdue() },
            GPS_CHECK_MS,
            GPS_CHECK_MS,
            TimeUnit.MILLISECONDS
        )
    }

    /**
     * Starts location updates if permissions are granted.
     */
    private fun startLocationUpdates() {
        if (ActivityCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) 
            != PackageManager.PERMISSION_GRANTED &&
            ActivityCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) 
            != PackageManager.PERMISSION_GRANTED) {
            // Permission not granted, location will not be available
            return
        }

        val locationRequest = LocationRequest.Builder(
            Priority.PRIORITY_HIGH_ACCURACY,
            GPS_INTERVAL_MS
        ).apply {
            setMinUpdateIntervalMillis(GPS_INTERVAL_MS)
            // Never save fixes up to deliver them together.
            setMaxUpdateDelayMillis(0)
        }.build()

        fusedLocationClient.requestLocationUpdates(
            locationRequest,
            locationCallback,
            Looper.getMainLooper()
        )
        try {
            // Also when GPS is off now: it starts once GPS is switched on.
            locationManager?.requestLocationUpdates(
                LocationManager.GPS_PROVIDER,
                GPS_INTERVAL_MS,
                0f,
                gpsListener,
                Looper.getMainLooper()
            )
        } catch (e: Exception) {
            // Fused location alone still works.
        }
    }

    /**
     * Stops listening to all sensors and location updates.
     */
    fun stopSensors() {
        if (!isRunning) return
        
        sensorManager.unregisterListener(this)
        fusedLocationClient.removeLocationUpdates(locationCallback)
        try { locationManager?.removeUpdates(gpsListener) } catch (e: Exception) {}
        gpsOverdueTask?.cancel(false)
        gpsOverdueTask = null
        synchronized(picker) {
            isRunning = false
            picker.reset()
        }
    }

    override fun onSensorChanged(event: SensorEvent?) {
        event ?: return

        latestSensorTimestampNs = maxOf(latestSensorTimestampNs, event.timestamp)

        when (event.sensor.type) {
            Sensor.TYPE_ACCELEROMETER -> {
                ax = event.values[0]
                ay = event.values[1]
                az = event.values[2]
            }
            Sensor.TYPE_LINEAR_ACCELERATION -> {
                Ax = event.values[0]
                Ay = event.values[1]
                Az = event.values[2]
            }
            Sensor.TYPE_GYROSCOPE -> {
                // Convert from rad/s to deg/s
                Gx = Math.toDegrees(event.values[0].toDouble()).toFloat()
                Gy = Math.toDegrees(event.values[1].toDouble()).toFloat()
                Gz = Math.toDegrees(event.values[2].toDouble()).toFloat()
            }
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {
        // Not used for this implementation
    }

    /**
     * Processes IMU data and sends it via callback.
     * Includes throttling to avoid overwhelming the event channel.
     */
    private fun processAndSendData() {
        try {
            val imuMap = mapOf(
                "type" to "imu",
                // Keep timestamp in epoch milliseconds for the existing database schema.
                "timestamp" to System.currentTimeMillis(),
                "ax" to ax,
                "ay" to ay,
                "az" to az,
                "gx" to Gx,
                "gy" to Gy,
                "gz" to Gz,
                "Ax" to Ax,
                "Ay" to Ay,
                "Az" to Az,
                // Sensor timestamps use elapsedRealtimeNanos and are monotonic,
                // unlike wall-clock timestamps.
                "sensor_timestamp_ns" to latestSensorTimestampNs
            )
            onDataCallback(imuMap)
        } catch (e: Exception) {
            // Log error but don't crash
            e.printStackTrace()
        }
    }

    /**
     * Cleanup resources.
     */
    fun cleanup() {
        stopSensors()
        imuExecutor.shutdownNow()
    }

    /**
     * Checks if all required sensors are available.
     */
    fun areSensorsAvailable(): Boolean {
        return accelerometer != null && 
               linearAcceleration != null && 
               gyroscope != null
    }
}
