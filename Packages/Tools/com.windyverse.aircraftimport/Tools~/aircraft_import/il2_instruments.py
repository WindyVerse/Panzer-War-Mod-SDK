"""IL-2 cockpit code (sidecar `instruments`) -> our generic bindings.

A needle binding moves one node by turns and slides, each [{axis, offset, inputs: [{channel, curve, extrapolate,
repeat, smoothTime, isAngle}]}] in degrees and metres. A switch draws a node only while a channel is within [min, max]; lamps shine with their own colour.
Only here are IL-2 variable names, its chunk frame and its cockpit damage bits known; an expression the parser cannot
express is skipped and reported, never approximated.
"""
import ast
import math
import re

from . import il2_conditions, il2_pressure
from .cockpit_description import ANGLES, EVER, TEXTURE_AXES

# IL-2 chunk angles (yaw about +Z, pitch about -Y, roll about -X, applied roll first) in the imported node's local
# space, where a chunk vector (x, y, z) is (-y, -x, z).
AXES = {"yaw": [0.0, 0.0, -1.0], "pitch": [-1.0, 0.0, 0.0], "roll": [0.0, -1.0, 0.0]}
SLOTS = ("yaw", "pitch", "roll")
# A chunk vector's x, y and z (chunkSetLocate's xyz) as directions in that local space.
SHIFT_AXES = ([0.0, -1.0, 0.0], [-1.0, 0.0, 0.0], [0.0, 0.0, 1.0])
TICK = 0.03  # s per IL-2 cockpit update, for the (n * old + new) / (n + 1) smoothing
# A two-valued branch (x > a ? b : c) jumps at its threshold; our curve passes both values within this gap of x.
BRANCH_GAP = 0.001

# The radio compass's beacon bearing on its own: no channel; read less the heading it is RadioCompassBearing.
RADIO_ABSOLUTE = "radio"
# name: (channel, index, scale, shift, default smoothing ticks) with value = scale * channel + shift
VARIABLES = {
    "altimeter": ("Altitude", 0, 1.0, 0.0, 0), "ias": ("Airspeed", 0, 1.0, 0.0, 0), "rpm": ("Rpm", 0, 1.0, 0.0, 0),
    "manifold": ("ManifoldPressure", 0, 1.0, 0.0, 0), "pictManifold": ("ManifoldPressure", 0, 1.0, 0.0, 3),
    "oil_in": ("OilTemperatureIn", 0, 1.0, 0.0, 0), "oil_out": ("OilTemperatureOut", 0, 1.0, 0.0, 0),
    "water_out": ("WaterTemperature", 0, 1.0, 0.0, 0), "fuel": ("Fuel", 0, 1.0, 0.0, 0),
    "blade": ("PropBladeAngle", 0, 1.0, 0.0, 0), "magneto": ("MagnetoSwitch", 0, 1.0, 0.0, 0),
    "compressor": ("CompressorStage", 0, 1.0, 0.0, 0), "throttle": ("ThrottleLever", 0, 1.0, 0.0, 10),
    "prop": ("PropLever", 0, 1.0, 0.0, 10), "mix": ("MixtureLever", 0, 1.0, 0.0, 8),
    # The radiator lever's opening and the engine's start stage; the stage is an integer, the lever 0..1.
    "radiator": ("RadiatorOpening", 0, 1.0, 0.0, 0), "engine_stage": ("EngineStage", 0, 1.0, 0.0, 0),
    # The lever a pilot moves (0..1) and the position it has reached are separate readings.
    "flap_lever": ("FlapLever", 0, 1.0, 0.0, 0), "gear_lever": ("GearLever", 0, 1.0, 0.0, 0),
    "gear_l": ("GearPosition", 0, 1.0, 0.0, 0), "gear_r": ("GearPosition", 1, 1.0, 0.0, 0),
    "gear_c": ("GearPosition", 2, 1.0, 0.0, 0), "gear_all": ("GearPosition", 3, 1.0, 0.0, 0),
    # Index 2 is the general brake command; IL-2's getBrake() is the brake that command has reached.
    "brake_all": ("Brake", 2, 1.0, 0.0, 0),
    # w.z: rad/s, nose left positive.
    "turn": ("YawRate", 0, -math.pi / 180.0, 0.0, 12),
    # Orientation.azimut(): the compass heading less 90 degrees.
    "azimuth": ("Heading", 0, 1.0, -90.0, 0), "vspeed": ("VerticalSpeed", 0, 1.0, 0.0, 199),
    "pictAiler": ("StickRoll", 0, 1.0, 0.0, 6), "pictElev": ("StickPitch", 0, 1.0, 0.0, 6),
    "rudder": ("Rudder", 0, 1.0, 0.0, 0), "brake_l": ("Brake", 0, 1.0, 0.0, 0),
    "brake_r": ("Brake", 1, 1.0, 0.0, 0), "tangage": ("PitchAttitude", 0, 1.0, 0.0, 0),
    "kren": ("RollAttitude", 0, 1.0, 0.0, 0), "flap": ("FlapPosition", 0, 1.0, 0.0, 0),
    "trim_ail": ("AileronTrim", 0, 1.0, 0.0, 0), "trim_elev": ("ElevatorTrim", 0, 1.0, 0.0, 0),
    "trim_rud": ("RudderTrim", 0, 1.0, 0.0, 0), "air_temp": ("AirTemperature", 0, 1.0, 0.0, 0),
    "clock": ("ClockHours", 0, 1.0, 0.0, 0),
    # getBall: the slip ball, damped as IL-2 does (3.8e-4 per millisecond).
    "ball": ("SlipBall", 0, 1.0, 0.0, 87),
    # The canopy's travel, 0 closed .. 1 open.
    "door": ("Canopy", 0, 1.0, 0.0, 0),
    # The K-14 gyro gunsight's needles, which the game's GyroSight smooths as the class does: the gyro reticle's lead
    # (degrees), the ring diamonds' offset, the wingspan knob (degrees) and the mode knob (0..2).
    "k14x": ("SightLeadYaw", 0, 1.0, 0.0, 0), "k14y": ("SightLeadPitch", 0, 1.0, 0.0, 0),
    "k14w": ("SightRing", 0, 1.0, 0.0, 0), "k14wingspan": ("SightSpanDial", 0, 1.0, 0.0, 0),
    "k14mode": ("SightModeDial", 0, 1.0, 0.0, 0),
    # Navigation: the autopilot's heading bug (compass degrees), the radio compass's beacon bearing (degrees right of
    # the nose, folded into -90..90) and its range, 0 at full signal .. 1 with none.
    "heading_bug": ("HeadingBug", 0, 1.0, 0.0, 0), "beacon_dir": ("BeaconBearing", 0, 1.0, 0.0, 0),
    "beacon_range": ("BeaconSignal", 0, -1.0, 1.0, 0),
    # Cockpit.getWaypoint: the waypoint's bearing, or the heading bug under realistic navigation, as WaypointBearing
    # does. waypointAzimuth(...) is the compass bearing, ...InvertMinus(...) the azimut() convention (bearing - 90),
    # ...Invert(...) the yaw convention (90 - bearing). radioCompassAzimuthInvertMinus() is the tuned beacon's bearing in
    # the azimut() convention: no channel reads it alone, only less the heading (RadioCompassBearing).
    "waypoint_bearing": ("WaypointBearing", 0, 1.0, 0.0, 0), "waypoint_azimut": ("WaypointBearing", 0, 1.0, -90.0, 0),
    "waypoint_yaw": ("WaypointBearing", 0, -1.0, 90.0, 0), "radio_azimut": (RADIO_ABSOLUTE, 0, 1.0, -90.0, 0),
    # Course autopilot on (fm.CT.courseAutopilotControl): our Heading and Route modes, above Level.
    "autopilot_mode": ("AutopilotMode", 0, 1.0, 0.0, 0),
    # TypePatinAutopilot.getPDI: the course autopilot's turn command, (headingBug - heading) / 30 clamped to +-1.
    "autopilot_turn": ("AutopilotTurn", 0, 1.0, 0.0, 0),
    # The boost (manual afterburner) lever, and an engine's fuel pump turning only while the tanks hold fuel.
    "boost": ("BoostLever", 0, 1.0, 0.0, 0), "fuel_pump_rpm": ("FuelPumpRpm", 0, 1.0, 0.0, 0),
    # CockpitB24D's spring switches: a handle that swings while the flaps or gear run (2 deg a tick to 30, then 0.8 a
    # tick back), and the gang switches below.
    "flapsLever": ("FlapTravel", 0, 30.0, 0.0, 4), "gearsLever": ("GearTravel", 0, 30.0, 0.0, 4),
    # A switch of one engine and the gang over all of them: the engine's pitch switch (low-passed by half a tick) and
    # cowl flap switch, the gang channels reading the common direction. The cowl flap channels already swing 0.2 a tick
    # and halve back as engineRadiators does (RadiatorTravel), so they take no smoothing of their own.
    "gang_pitch": ("PitchSwitch", 0, 1.0, 0.0, 1), "gang_pitch_all": ("PitchSwitchAll", 0, 1.0, 0.0, 1),
    "gang_radiator": ("RadiatorTravel", 0, 1.0, 0.0, 0), "gang_radiator_all": ("RadiatorTravelAll", 0, 1.0, 0.0, 0),
}
# A reading of one engine keeps that engine in its rewritten name: fm.EI.engines[1].getRPM() is rpm_e1.
ENGINE = r"fm\.EI\.engines\[(\d+)\]\."
ENGINE_TAG = re.compile(r"(\w+)_e(\d+)\Z")
CASTS = r"\(\(Cockpit\w+\)\s*Cockpit\w+\.this\)\.|Cockpit\w+\.this\.|\bthis\.|\((?:float|double)\)"
# CockpitB24D's gang switch: `f5 != 0 ? f5 : <one engine's switch> * k`, f5 being the gang's pose while every engine's
# switch points the same way (-k at full travel), so the part reads k * (own - 2 * gang).
GANG = re.compile(r"\b(\w+) != 0(?:\.0)? \? \1 : (.+)\Z")
GANG_SWITCHES = ((re.compile(r"\bengine([1-4])PropPitch\b"), "gang_pitch", -1),
                 (re.compile(r"\bengineRadiators\[(\d)\]"), "gang_radiator", 0))
JAVA_NUMBER = r"(?<![\w.])(\d+(?:\.\d+)?(?:E-?\d+)?)[fd]\b"
REWRITES = (
    (CASTS, ""),
    (JAVA_NUMBER, r"\1"),
    (r"interp\(setNew\.(\w+), setOld\.\1, f\)", r"\1"),
    (r"setNew\.(\w+)\.getDeg\([^()]*\)", r"\1"),
    # An AnglesFork field read in the tick that sets it: the value of the tick before, the same reading.
    (r"setOld\.(\w+)\.getDeg\([^()]*\)", r"\1"),
    (r"fm\.Or\.azimut\(\)", "azimuth"),
    (r"\bwaypointAzimuthInvertMinus\([^()]*\)", "waypoint_azimut"),
    (r"\bwaypointAzimuthInvert\([^()]*\)", "waypoint_yaw"),
    (r"\bwaypointAzimuth\([^()]*\)", "waypoint_bearing"),
    (r"\bradioCompassAzimuthInvertMinus\(\)", "radio_azimut"),
    (r"setNew\.(\w+)", r"\1"),
    (r"Pitot\.Indicator\(fm\.Loc\.z, fm\.getSpeedKMH\(\)\)", "ias"),
    (r"World\.getTimeofDay\(\)", "clock"), (r"getBall\([\d.]+\)", "ball"),
    # Both selector ends must be the same engine, else the pattern leaves the call unbound.
    (rf"Math\.toDegrees\({ENGINE}getPropPhi\(\) - fm\.EI\.engines\[\1\]\.getPropPhiMin\(\)\)", r"blade_e\1"),
    (ENGINE + r"getRPM\(\)", r"rpm_e\1"), (ENGINE + r"getManifoldPressure\(\)", r"manifold_e\1"),
    (ENGINE + "tOilIn", r"oil_in_e\1"), (ENGINE + "tOilOut", r"oil_out_e\1"),
    (ENGINE + "tWaterOut", r"water_out_e\1"),
    (ENGINE + r"getControlMagnetos\(\)", r"magneto_e\1"),
    (ENGINE + r"getControlCompressor\(\)", r"compressor_e\1"),
    (ENGINE + r"getControlThrottle\(\)", r"throttle_e\1"),
    (ENGINE + r"getControlProp\(\)", r"prop_e\1"),
    (ENGINE + r"getControlMix\(\)", r"mix_e\1"),
    (ENGINE + r"getControlRadiator\(\)", r"radiator_e\1"), (ENGINE + r"getStage\(\)", r"engine_stage_e\1"),
    (ENGINE + r"getControlManualAfterburner\(\)", r"boost_e\1"),
    # A fuel pressure that follows the engine's speed while the tanks are not dry (CockpitLA_5FN).
    (r"fm\.M\.fuel > 1\.0 \? cvt\(rpm_e(\d+),([^()]*)\) : 0\.0\b", r"cvt(fuel_pump_rpm_e\1,\2)"),
    (r"fm\.M\.fuel", "fuel"), (r"fm\.CT\.getRudder\(\)", "rudder"), (r"fm\.CT\.getBrakeL\(\)", "brake_l"),
    (r"fm\.CT\.getBrakeR\(\)", "brake_r"), (r"fm\.Or\.getTangage\(\)", "tangage"), (r"\bw\.z\b", "turn"),
    (r"fm\.Or\.getKren\(\)", "kren"), (r"fm\.CT\.getFlap\(\)", "flap"),
    (r"fm\.CT\.getTrimAileronControl\(\)", "trim_ail"), (r"fm\.CT\.getTrimElevatorControl\(\)", "trim_elev"),
    (r"fm\.CT\.getTrimRudderControl\(\)", "trim_rud"),
    # A lever's command: the throttle lever of one engine, the flap and gear handles.
    (r"fm\.CT\.PowerControlArr\[(\d+)\]", r"throttle_e\1"),
    (r"fm\.CT\.PowerControl\b", "throttle"), (r"fm\.CT\.getPowerControl\(\)", "throttle"),
    (r"fm\.CT\.FlapsControl\b", "flap_lever"), (r"fm\.CT\.GearControl\b", "gear_lever"),
    # A position reached: the legs and the whole undercarriage, and the brake.
    (r"fm\.CT\.getGearL\(\)", "gear_l"), (r"fm\.CT\.getGearR\(\)", "gear_r"),
    (r"fm\.CT\.getGearC\(\)", "gear_c"), (r"fm\.CT\.getGear\(\)", "gear_all"),
    (r"fm\.CT\.getBrake\(\)", "brake_all"), (r"fm\.CT\.BrakeControl\b", "brake_all"),
    # IL-2 derives these fields from the trim the pilot set, so they carry the getters' sign and range.
    (r"fm\.CT\.trimAileron\b", "trim_ail"), (r"fm\.CT\.trimElevator\b", "trim_elev"),
    (r"fm\.CT\.trimRudder\b", "trim_rud"),
    (r"fm\.getVertSpeed\(\)", "vspeed"),
    (r"Pitot\.Indicator\(fm\.Loc\.z, fm\.getSpeed2KMH\(\)\)", "ias"),
    (r"Atmosphere\.temperature\(\s*fm\.Loc\.z\s*\) - 273\.15", "air_temp"),
    (r"fm\.CT\.getCockpitDoor\(\)", "door"),
    (r"getBeaconDirection\(\)", "beacon_dir"), (r"getBeaconRange\(\)", "beacon_range"),
    (r"(?:\(\(\w+\)\s*aircraft\(\)\)|\baircraft\(\))\.headingBug\b", "heading_bug"),
    # CockpitBF_110C4B's autopilot course dial: the aircraft's getCourse() returns headingBug.
    (r"\(\(\w+\)\s*aircraft\(\)\)\.getCourse\(\)", "heading_bug"),
    (r"\(\(\w+\)\s*aircraft\(\)\)\.getPDI\(\)", "autopilot_turn"),
    (r"fm\.CT\.courseAutopilotControl \? (-?[\d.]+) : (-?[\d.]+)", r"step(autopilot_mode, 1.5, \1, \2)"),
    (r"\b(\w+) > ([\d.]+) \? (-?[\d.]+) : (-?[\d.]+)", r"step(\1, \2, \3, \4)"),
    (r"\b(\w+) <= ([\d.]+) \? (-?[\d.]+) : (-?[\d.]+)", r"step(\1, \2, \4, \3)"),
)
# A setNew field written as its own low-pass of a source: A * setOld.<field> + <source>, or the same divided.
FILTER = re.compile(r"\s*(\d+(?:\.\d+)?)\s*\*\s*setOld\.(\w+)\s*\+\s*(.+)\Z")
FILTER_DIVIDED = re.compile(r"\s*\(\s*(\d+(?:\.\d+)?)\s*\*\s*setOld\.(\w+)\s*\+\s*(.+?)\s*\)\s*\/\s*(\d+(?:\.\d+)?)\s*\Z")

# --- Conditions, stepped and derived readings (cockpit conditions round) ---
VARIABLES.update({
    # Lamps and switches the pilot works: landing and navigation lights, the cockpit lights, and a trigger group
    # (WeaponControl[k]: 0 machine guns, 1 cannon).
    "landing_light": ("LandingLight", 0, 1.0, 0.0, 0), "nav_lights": ("NavLights", 0, 1.0, 0.0, 0),
    "cockpit_lights": ("CockpitLights", 0, 1.0, 0.0, 0), "trigger": ("Trigger", 0, 1.0, 0.0, 0),
    # Fm.Gears.bIsHydroOperable: hydraulic pressure up, 0 or 1.
    "hydraulics": ("HydraulicPressure", 0, 1.0, 0.0, 0),
    # A gun's rounds by the weapon entry its hook belongs to (Parser.guns).
    "weapon_rounds": ("WeaponRounds", 0, 1.0, 0.0, 0),
    # CockpitB24D: the mean of the four engines' rpm (vacuum pump), and an engine's pump pressure
    # (rpmGeneratedPressure: 0.1 % of the way up a frame, 1 % down, drained when rolled past 110 deg), which the
    # PumpRpm channel models itself.
    "rpm_mean": ("RpmMean", 0, 1.0, 0.0, 0), "pump_rpm": ("PumpRpm", 0, 1.0, 0.0, 0),
    # CockpitB24D's pilot direction indicator: the bombsight's PDI, right positive.
    "bombsight_pdi": ("BombsightPdi", 0, 1.0, 0.0, 0),
    # The bomb aimer positions (CockpitB24D_Bombardier, CockpitHE_111H6_Bombardier): the sight's own state, in the
    # aircraft class's units (BombSight keeps them): the forward angle and the angle it was set to in degrees, the head
    # turn -1..1, the drift, the clutch 0/1. The doors' opening 0..1.
    "bombsight_angle": ("BombsightAngle", 0, 1.0, 0.0, 0),
    "bombsight_set_angle": ("BombsightSetAngle", 0, 1.0, 0.0, 0),
    "bombsight_turn": ("BombsightHeadTurn", 0, 1.0, 0.0, 0),
    "bombsight_drift": ("BombsightDrift", 0, 1.0, 0.0, 0),
    "bombsight_clutch": ("BombsightClutch", 0, 1.0, 0.0, 0),
    "bay_door": ("BombBayDoor", 0, 1.0, 0.0, 0),
    # A turret's gun (gunner positions): its turn right of its rest direction and its rise above it, degrees, as
    # CockpitGunner.moveGun's Orient.getYaw / getTangage; the index is the turret's (gunner_yaw_e<k>). A position's own
    # gun is its turret (il2_cockpit_description.own_gun); another is read through fm.turret[k].tu, whose azimuth
    # tu[0] is -getYaw (Orient.getAzimut). IL-2's turret order is the airframe's flightTurretDatas order.
    "gunner_yaw": ("GunnerYaw", 0, 1.0, 0.0, 0), "gunner_pitch": ("GunnerPitch", 0, 1.0, 0.0, 0),
})
# The bombsight fields of the aircraft class, read through a cast of aircraft() or fm.actor.
SIGHT_FIELD = r"\(\(\w+\)\s*(?:aircraft\(\)|fm\.actor)\)\."
# CockpitB24D's PDI: a table of |PDI| turned the other way for a right deflection, as one odd curve.
SIGNED_TABLE = re.compile(r"\(\s*floatindex\(cvt\(\(\s*Math\.abs\(\(\s*(\w+)\s*\)\)\s*\),\s*0\.0,\s*([\d.]+),\s*"
                          r"0\.0,\s*([\d.]+)\),\s*(\w+)\)\s*\)\s*\*\s*\(\(\(\s*\1\s*\)\s*>\s*0\.0\)\s*\?\s*"
                          r"(-?[\d.]+)\s*:\s*(-?[\d.]+)\)")
REWRITES = REWRITES + (
    # CockpitHE_111H6's right pitch indicator subtracts the left engine's minimum blade angle; both engines share it.
    (rf"Math\.toDegrees\({ENGINE}getPropPhi\(\) - fm\.EI\.engines\[\d+\]\.getPropPhiMin\(\)\)", r"blade_e\1"),
    (r"\brpmGeneratedPressure\[(\d+)\]", r"pump_rpm_e\1"),
    (r"\(\(\w+\)aircraft\(\)\)\.getBombSightPDI\(\)", "bombsight_pdi"),
    (SIGHT_FIELD + r"fSightCurForwardAngle\b", "bombsight_angle"),
    (SIGHT_FIELD + r"fSightSetForwardAngle\b", "bombsight_set_angle"),
    (SIGHT_FIELD + r"fSightHeadTurn\b", "bombsight_turn"),
    (SIGHT_FIELD + r"fSightCurSideslip\b", "bombsight_drift"),
    (SIGHT_FIELD + r"bSightClutch\b", "bombsight_clutch"),
    (r"\(\s*bombsight_clutch\s*\) \? (-?[\d.]+) : (-?[\d.]+)", r"step(bombsight_clutch, 0.5, \1, \2)"),
    (r"\baircraft\(\)\.getBayDoor\(\)", "bay_door"),
    (r"\bfm\.turret\[(\d+)\]\.tu\[0\]", r"(-gunner_yaw_e\1)"), (r"\bfm\.turret\[(\d+)\]\.tu\[1\]", r"gunner_pitch_e\1"),
    # CockpitHE_111H6_Bombardier's altimeter reads the altitude above sea level as the pilot's does.
    (r"\bfm\.getAltitude\(\)", "altimeter"),
    (SIGNED_TABLE.pattern, r"signed_table(\1, \2, \3, \4, \5, \6)"),
    (r"\(\s*0\.25 \* rpm_e0 \+ 0\.25 \* rpm_e1 \+ 0\.25 \* rpm_e2 \+ 0\.25 \* rpm_e3\s*\)", "rpm_mean"),
    (r"fm\.CT\.(?:save)?WeaponControl\[(\d+)\]", r"trigger_e\1"),
    (r"fm\.AS\.bLandingLightOn\b", "landing_light"), (r"fm\.AS\.bNavLightsOn\b", "nav_lights"),
    (r"\bcockpitLightControl\b", "cockpit_lights"),
    (r"fm\.Gears\.(?:bIsHydroOperable\b|isHydroOperable\(\))", "hydraulics"),
    (r"\b(trigger_e\d+|landing_light|nav_lights|cockpit_lights|hydraulics) \? (-?[\d.]+) : (-?[\d.]+)",
     r"step(\1, 0.5, \2, \3)"),
    # CockpitBF_110C4B's mixture levers interpolate one engine's new value with the other's old one: the new one.
    (r"\binterp\((\w+), setOld\.\w+, f\)", r"\1"),
)
FUNCTIONS = {"sqrt": math.sqrt, "tan": math.tan}
# Functions only defined from 0: their reading is clamped there first.
NON_NEGATIVE = (math.sqrt,)
# Where a channel is sampled for a function of it: dense near 0, where roots are steep.
SAMPLES = {channel: (0.0, 0.001, 0.01, 0.1, 1.0, 5.0, 20.0, 50.0, 100.0, 250.0, 600.0, 1000.0, 1500.0, 2000.0, 2600.0,
                     3200.0, 4000.0, 5000.0) for channel in ("Rpm", "RpmMean")}
# Channels that never read below 0, so that (int) of one is a floor.
# The Lotfe's reticle runs on the tangent of the sight's angle (CockpitHE_111H6_Bombardier), degrees.
SAMPLES.update({channel: tuple(float(a) for a in range(-20, 90, 5)) for channel in ("BombsightAngle", "BombsightSetAngle")})
SAMPLES.update({channel: tuple(float(a) for a in range(-180, 181, 5)) for channel in ("GunnerYaw", "GunnerPitch")})
STEPPED = ("PropBladeAngle", "WeaponRounds", "Rpm", "Fuel")
MACRO_NAME = re.compile(r"(?<![\w.])([A-Za-z_]\w*)\b(?!\s*[(\[])")
MACRO_DEPTH = 4
# A field low-passing an expression: a * <field> + <expression>, the field read old or new.
FIELD_FILTER = re.compile(r"\s*(\d+(?:\.\d+)?)\s*\*\s*(?:setOld\.)?(\w+)\s*\+\s*(.+)\Z")


# An expression the parser cannot read in closed form, of readings that all have SAMPLES, is sampled: between each
# channel's first and last sample in SAMPLED_STEPS steps, at its own samples and where a literal of the expression
# falls, halved up to SAMPLED_SPLITS times where a midpoint is off the chord (a knee between samples), then thinned to
# the points that stay within SAMPLED_TOLERANCE (degrees or metres). With two readings each value of the second gets
# such a curve; they need as many points each, as the runtime blends them point by point (InstrumentCurveFamily), and
# only the rows the blend cannot rebuild are kept.
SAMPLED_STEPS = 180
SAMPLED_SPLITS = 10
# Where a halved interval's end slopes are read, as a part of the interval.
KNEE_PROBE = 1e-4
SAMPLED_TOLERANCE = 0.01
SAMPLED_READINGS = 2
JAVA_LITERAL = re.compile(r"(?<![\w.])\d+(?:\.\d+)?(?:E-?\d+)?")


def _java_cvt(value, low, high, out_low, out_high):
    """Cockpit.cvt: out_low below low, out_high above high, linear between."""
    if value < low:
        return out_low
    if value > high:
        return out_high
    if high == low:
        return out_high
    return out_low + (out_high - out_low) * (value - low) / (high - low)


class _JavaMath:
    min = staticmethod(min)
    max = staticmethod(max)
    abs = staticmethod(abs)
    sqrt = staticmethod(lambda v: math.sqrt(max(v, 0.0)))
    tan = staticmethod(math.tan)


def _python_ternaries(text):
    """Java `a ? b : c` (CFR parenthesises each), && || and ! as Python."""
    text = re.sub(r"&&", " and ", text)
    text = re.sub(r"\|\|", " or ", text)
    text = re.sub(r"!(?!=)", " not ", text)
    while "?" in text:
        question = text.index("?")
        depth, opening = 0, None
        for i in range(question - 1, -1, -1):
            if text[i] == ")":
                depth += 1
            elif text[i] == "(":
                if depth == 0:
                    opening = i
                    break
                depth -= 1
        if opening is None:
            text, opening = "(" + text + ")", 0
        depth, closing = 0, None
        for i in range(opening, len(text)):
            if text[i] == "(":
                depth += 1
            elif text[i] == ")":
                depth -= 1
                if depth == 0:
                    closing = i
                    break
        found = il2_conditions.ternary(text[opening + 1:closing])
        if closing is None or found is None:
            raise Unsupported("a ternary")
        test, yes, no = found
        text = text[:opening] + "((%s) if (%s) else (%s))" % (yes, test, no) + text[closing + 1:]
    return text


def _at(points, x):
    """The polyline through `points` (x ascending) at x, held at its ends."""
    if x <= points[0][0]:
        return points[0][1]
    if x >= points[-1][0]:
        return points[-1][1]
    low, high = 0, len(points) - 1
    while high - low > 1:
        middle = (low + high) // 2
        if points[middle][0] <= x:
            low = middle
        else:
            high = middle
    (x0, y0), (x1, y1) = points[low], points[high]
    return y0 + (y1 - y0) * (x - x0) / (x1 - x0)


def _refined(function, grid, tolerance):
    """[(x, function(x))] over grid, an interval halved while its midpoint is off the chord by more than tolerance."""
    points = []
    for x0, x1 in zip(grid, grid[1:]):
        points.extend(_halved(function, x0, function(x0), x1, function(x1), tolerance, SAMPLED_SPLITS))
    points.append((grid[-1], function(grid[-1])))
    return points


def _halved(function, x0, y0, x1, y1, tolerance, splits):
    middle = (x0 + x1) / 2
    y = function(middle)
    if splits == 0 or abs((y0 + y1) / 2 - y) <= tolerance:
        return [(x0, y0)]
    knee = _knee(function, x0, y0, x1, y1, tolerance)
    if knee is not None:
        return [(x0, y0), knee]
    return _halved(function, x0, y0, middle, y, tolerance, splits - 1) + \
        _halved(function, middle, y, x1, y1, tolerance, splits - 1)


def _knee(function, x0, y0, x1, y1, tolerance):
    """The one corner between x0 and x1 of a function straight on either side of it, where the lines through either
    end meet; None when it is not one corner."""
    step = (x1 - x0) * KNEE_PROBE
    left = (function(x0 + step) - y0) / step
    right = (y1 - function(x1 - step)) / step
    if abs(left - right) < 1e-12:
        return None
    x = (y1 - y0 - right * x1 + left * x0) / (left - right)
    if not x0 < x < x1:
        return None
    y = function(x)
    for a, b, c, d in ((x0, y0, x, y), (x, y, x1, y1)):
        for t in (0.25, 0.5, 0.75):
            at = a + (c - a) * t
            if abs(b + (d - b) * t - function(at)) > tolerance:
                return None
    return x, y


def _thin(points, tolerance):
    """The fewest of `points` (x ascending) whose polyline stays within tolerance of every point."""
    kept, start = [points[0]], 0
    while start < len(points) - 1:
        end = start + 1
        while end + 1 < len(points) and _spans(points, start, end + 1, tolerance):
            end += 1
        kept.append(points[end])
        start = end
    return kept


def _spans(points, start, end, tolerance):
    (x0, y0), (x1, y1) = points[start], points[end]
    for x, y in points[start + 1:end]:
        if abs(y0 + (y1 - y0) * (x - x0) / (x1 - x0) - y) > tolerance:
            return False
    return True


def _normalize(text):
    """The class's own spelling of an expression without casts, receivers and Java literals."""
    text = re.sub(CASTS, "", text)
    return re.sub(JAVA_NUMBER, r"\1", text)


class Unsupported(Exception):
    pass


class Linear:
    """a * channel + b, wrapped into [0, period) when period is set. ticks: the reading's own smoothing (a class field
    that low-passes it); step: the channel read in whole steps of it, step * floor(channel / step)."""

    def __init__(self, name, a, b, period=None, ticks=None, step=0.0):
        self.name, self.a, self.b, self.period = name, a, b, period
        self.ticks, self.step = ticks, step

    def like(self, a, b, period=None):
        return Linear(self.name, a, b, period, self.ticks, self.step)


class Step:
    def __init__(self, source, threshold, above, below):
        self.source, self.threshold, self.above, self.below = source, threshold, above, below


class Sum:
    """constant + the inputs' curves."""

    def __init__(self, constant=0.0, inputs=()):
        self.constant, self.inputs = constant, list(inputs)


class Parser:
    def __init__(self, tables, ticks, constants, pumps=None):
        self.tables, self.ticks, self.constants = tables, ticks, constants
        # The class's pump pressure fields, and the models of the pressure readings met, by their stand-in name.
        self.pumps, self.pressures = pumps or {}, {}
        # setNew fields resolved to one reading, by name: the same tuple as VARIABLES, with the field's own smoothing.
        self.fields = {}
        # Set when an expression read a class constant: its part then holds a fixed pose.
        self.read_constant = False
        # Class fields that low-pass an expression, as the text they stand for (_resolve_filters); a gun hook array
        # element (`gun[4]`) by the weapon entry it is.
        self.macros, self.guns = {}, {}

    def variable(self, name):
        """(channel, index, scale, shift, ticks) of one reading; an engine tag sets its index."""
        if name in self.fields:
            return self.fields[name]
        tag = ENGINE_TAG.match(name)
        if tag is not None and tag.group(1) in VARIABLES:
            channel, _, scale, shift, ticks = VARIABLES[tag.group(1)]
            return channel, int(tag.group(2)), scale, shift, ticks
        return VARIABLES[name]

    def input(self, name, points, extrapolate=False, repeat=0.0, linear=None, divisor=None):
        channel, index, _, _, ticks = self.variable(name)
        if channel == RADIO_ABSOLUTE:
            raise Unsupported("the radio compass's bearing without the heading")
        points = sorted([round(x, 9), round(y, 6)] for x, y in points)
        # A resolved field carries its own smoothing; the class-wide table is keyed for VARIABLES names.
        if name not in self.fields:
            ticks = self.ticks.get(name, ticks)
        if linear is not None and linear.ticks is not None:
            ticks = linear.ticks
        found = {"channel": channel, "index": index, "curve": points, "extrapolate": extrapolate, "repeat": round(repeat, 12),
                 "smoothTime": round(ticks * TICK, 3), "isAngle": channel in ANGLES}
        if linear is not None and linear.step:
            found["step"] = round(linear.step, 9)
        if divisor is not None:
            found["divisor"] = divisor
        if name in self.pressures:
            found["pressure"] = self.pressures[name]
        return found

    def total(self, value):
        """Any value as degrees."""
        if isinstance(value, float):
            return Sum(value)
        if isinstance(value, Sum):
            return value
        if isinstance(value, Step):
            name, points = self.branch_points(value)
            return Sum(0.0, [self.input(name, points)])
        if isinstance(value, Linear) and value.period is None:
            return Sum(0.0, [self.input(value.name, [(0.0, value.b), (1.0, value.a + value.b)], True, linear=value)])
        raise Unsupported("not an angle")

    def evaluate(self, node):
        if isinstance(node, ast.Constant) and isinstance(node.value, (int, float)):
            return float(node.value)
        if isinstance(node, ast.Name):
            if node.id not in VARIABLES and node.id in self.constants:
                self.read_constant = True
                return self.constants[node.id]
            tag = ENGINE_TAG.match(node.id)
            is_engine_reading = tag is not None and tag.group(1) in VARIABLES
            if node.id not in VARIABLES and node.id not in self.fields and not is_engine_reading:
                raise Unsupported(node.id)
            _, _, a, b, _ = self.variable(node.id)
            return Linear(node.id, a, b)
        if isinstance(node, ast.UnaryOp) and isinstance(node.op, ast.USub):
            return self.scale(self.evaluate(node.operand), -1.0)
        if isinstance(node, ast.BinOp):
            left, right = self.evaluate(node.left), self.evaluate(node.right)
            if isinstance(node.op, (ast.Add, ast.Sub)):
                return self.add(left, self.scale(right, -1.0) if isinstance(node.op, ast.Sub) else right)
            if isinstance(node.op, ast.Mult):
                if isinstance(left, float):
                    left, right = right, left
                if isinstance(right, float):
                    return self.scale(left, right)
            if isinstance(node.op, ast.Div) and isinstance(right, float):
                return self.scale(left, 1.0 / right)
            if isinstance(node.op, ast.Mod) and isinstance(left, Linear) and isinstance(right, float):
                return self.wrap(left, right)
            raise Unsupported(type(node.op).__name__)
        if isinstance(node, ast.Call) and isinstance(node.func, ast.Name):
            if node.func.id == "cvt":
                return self.cvt(*[self.evaluate(a) for a in node.args])
            if node.func.id == "floatindex":
                return self.table(node)
            if node.func.id == "step":
                return Step(*[self.evaluate(a) for a in node.args])
            if node.func.id in ("int", "smooth", "signed_table"):
                return self.special(node)
        if isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute) \
                and getattr(node.func.value, "id", "") == "Math" and node.func.attr in FUNCTIONS:
            return self.function(self.evaluate(node.args[0]), FUNCTIONS[node.func.attr])
        raise Unsupported(ast.dump(node)[:60])

    def scale(self, value, k):
        if isinstance(value, float):
            return value * k
        if isinstance(value, Linear):
            return value.like(value.a * k, value.b * k, value.period and value.period * abs(k))
        if isinstance(value, Sum):
            return Sum(value.constant * k, [self.scaled_input(i, k) for i in value.inputs])
        raise Unsupported("scaled step")

    @staticmethod
    def scaled_input(entry, k):
        scaled = dict(entry, curve=[[x, y * k] for x, y in entry.get("curve", [])])
        if "second" in entry:
            del scaled["curve"]
            scaled["second"] = dict(entry["second"], curves=[
                {"at": row["at"], "curve": [[x, y * k] for x, y in row["curve"]]} for row in entry["second"]["curves"]])
        return scaled

    def add(self, left, right):
        if isinstance(left, float) and isinstance(right, float):
            return left + right
        for value, k in ((left, right), (right, left)):
            if isinstance(value, Linear) and value.period is None and isinstance(k, float):
                return value.like(value.a, value.b + k)
        left, right = self.total(left), self.total(right)
        return Sum(left.constant + right.constant, left.inputs + right.inputs)

    def wrap(self, value, period):
        if value.period is None:
            if value.b != 0:
                raise Unsupported("shifted modulo")
            return value.like(value.a, 0.0, period)
        if abs(value.period / period - round(value.period / period)) > 1e-9:
            raise Unsupported("modulo of unrelated periods")
        return value.like(value.a, 0.0, period)

    def branch_points(self, step):
        """The curve points of a two-valued branch: its lower value, then its higher one past the threshold."""
        if not (isinstance(step.above, float) and isinstance(step.below, float)):
            raise Unsupported("branch of a compound value")
        at = (step.threshold - step.source.b) / step.source.a
        return step.source.name, [(at, step.below), (at + BRANCH_GAP, step.above)]

    def cvt(self, value, low, high, out_low, out_high):
        def clamp(v):
            return out_low + (out_high - out_low) * (min(max(v, low), high) - low) / (high - low)

        if isinstance(value, float) and isinstance(high, float):
            return clamp(value)
        if not isinstance(high, float):
            return self.divided(value, low, high, out_low, out_high)
        if isinstance(value, Step):
            name, points = self.branch_points(value)
            return Sum(0.0, [self.input(name, [(x, clamp(y)) for x, y in points])])
        if isinstance(value, Sum) and len(value.inputs) == 1 and not value.inputs[0]["extrapolate"] \
                and not value.inputs[0]["repeat"]:
            # A cvt of a clamped curve: the curve again, cut where it crosses the outer range.
            entry = value.inputs[0]
            points = []
            for (x0, y0), (x1, y1) in zip(entry["curve"], entry["curve"][1:]):
                points.append((x0, y0 + value.constant))
                for edge in (low, high):
                    a, b = y0 + value.constant - edge, y1 + value.constant - edge
                    if a * b < 0:
                        points.append((x0 + (x1 - x0) * a / (a - b), edge))
            last = entry["curve"][-1]
            points.append((last[0], last[1] + value.constant))
            return Sum(0.0, [dict(entry, curve=sorted([round(x, 9), round(clamp(y), 6)] for x, y in points))])
        if not isinstance(value, Linear):
            raise Unsupported("cvt of a compound value")
        points = [((low - value.b) / value.a, out_low), ((high - value.b) / value.a, out_high)]
        repeat = value.period / abs(value.a) if value.period else 0.0
        return Sum(0.0, [self.input(value.name, points, repeat=repeat, linear=value)])

    def table(self, node):
        """floatindex(cvt(x, low, high, 0, n), table): the table's entries spread over [low, high]."""
        inner, name = node.args
        if not (isinstance(inner, ast.Call) and getattr(inner.func, "id", "") == "cvt"
                and isinstance(name, ast.Name) and name.id in self.tables):
            raise Unsupported("floatindex")
        value, low, high, first, last = [self.evaluate(a) for a in inner.args]
        if not isinstance(value, Linear) or value.period or first != 0:
            raise Unsupported("floatindex argument")
        points = [((low + (high - low) * i / last - value.b) / value.a, y)
                  for i, y in enumerate(self.tables[name.id]) if i <= last]
        return Sum(0.0, [self.input(value.name, points, linear=value)])

    def rewrite(self, text):
        for pattern, replacement in REWRITES:
            text = re.sub(pattern, replacement, text)
        return text

    # --- Conditions, stepped and derived readings (cockpit conditions round) ---

    def expand(self, text):
        """The rewritten text with the B-24's per-engine switch fields, the guns' rounds and the low-pass fields put
        in; after _gang, which reads the switch fields itself."""
        for pattern, name, offset in GANG_SWITCHES:
            text = pattern.sub(lambda m, name=name, offset=offset: "%s_e%d" % (name, int(m.group(1)) + offset), text)
        text = il2_conditions.ROUNDS.sub(self._rounds, text)
        for _ in range(MACRO_DEPTH):
            expanded = MACRO_NAME.sub(lambda m: self.macros.get(m.group(1), m.group(0)), text)
            if expanded == text:
                break
            text = expanded
        return text

    def _rounds(self, match):
        key = "%s[%s]" % (match.group(1), match.group(2))
        if key not in self.guns:
            raise Unsupported("%s has no weapon entry" % key)
        return "weapon_rounds_e%d" % self.guns[key]

    def reading(self, text):
        """(channel, index, scale, shift) of a condition's reading, which must be one linear channel."""
        text = self.expand(self.rewrite(il2_conditions.normalize(text)))
        try:
            value = self.evaluate(ast.parse(text, mode="eval").body)
        except SyntaxError:
            raise Unsupported(text[:60]) from None
        if not isinstance(value, Linear) or value.period is not None or value.step:
            raise Unsupported("a condition on " + text[:60])
        channel, index, _, _, _ = self.variable(value.name)
        if channel == RADIO_ABSOLUTE:
            raise Unsupported(text[:60])
        return channel, index, value.a, value.b

    def special(self, node):
        if node.func.id == "signed_table":
            return self.signed_table(node)
        if node.func.id == "smooth":
            value, ticks = self.evaluate(node.args[0]), self.evaluate(node.args[1])
            if isinstance(value, Linear):
                return Linear(value.name, value.a, value.b, value.period, ticks, value.step)
            if isinstance(value, Sum):
                return Sum(value.constant, [dict(i, smoothTime=max(i["smoothTime"], round(ticks * TICK, 3)))
                                            for i in value.inputs])
            raise Unsupported("smoothed branch")
        # (int)(a * x): Java truncates toward zero; for a reading that is not negative that is a * step * floor(x /
        # step) with step = 1 / |a|.
        value = self.evaluate(node.args[0])
        if not isinstance(value, Linear) or value.b != 0 or value.period or value.step \
                or self.variable(value.name)[0] not in STEPPED:
            raise Unsupported("(int) of a compound value")
        return Linear(value.name, value.a, 0.0, None, value.ticks, 1.0 / abs(value.a))

    def signed_table(self, node):
        """signed_table(x, high, n, table, right, left): table[i] at |x| = high * i / n, times `right` for x > 0 and
        `left` otherwise."""
        value = self.evaluate(node.args[0])
        high, steps = self.evaluate(node.args[1]), self.evaluate(node.args[2])
        name = node.args[3].id
        right, left = self.evaluate(node.args[4]), self.evaluate(node.args[5])
        if not isinstance(value, Linear) or value.b != 0 or value.period or name not in self.tables:
            raise Unsupported("a signed table of a compound value")
        table, last = self.tables[name], int(steps)
        points = []
        for i in range(min(last, len(table) - 1) + 1):
            x = high * i / last
            points.append((-x / value.a, left * table[i]))
            if i:
                points.append((x / value.a, right * table[i]))
        return Sum(0.0, [self.input(value.name, sorted(points), linear=value)])

    def function(self, value, function):
        """A function of one reading, sampled where its channel reads (SAMPLES) or over a curve's points."""
        if isinstance(value, Linear) and value.period is None and not value.step:
            channel = self.variable(value.name)[0]
            if channel not in SAMPLES:
                raise Unsupported("a function of " + channel)
            floor = 0.0 if function in NON_NEGATIVE else -math.inf
            points = [(x, function(max(value.a * x + value.b, floor))) for x in SAMPLES[channel]]
            return Sum(0.0, [self.input(value.name, points, linear=value)])
        if isinstance(value, Sum) and len(value.inputs) == 1 and not value.inputs[0]["extrapolate"] \
                and not value.inputs[0]["repeat"]:
            entry = value.inputs[0]
            floor = 0.0 if function in NON_NEGATIVE else -math.inf
            curve = [[x, round(function(max(y + value.constant, floor)), 6)] for x, y in entry["curve"]]
            return Sum(0.0, [dict(entry, curve=curve)])
        raise Unsupported("a function of a compound value")

    def divided(self, value, low, high, out_low, out_high):
        """cvt(x, 0, H(y), ..) with H a reading: x read as x / H, H a curve of its own channel (CockpitB24D's fuel
        pressure, which rises to 200 at 2000 rpm with 100 kg of fuel and less with less)."""
        if not (isinstance(value, Linear) and value.period is None and not value.step and value.b == 0
                and value.a > 0 and low == 0 and isinstance(out_low, float) and isinstance(out_high, float)):
            raise Unsupported("cvt over a reading")
        if isinstance(high, Linear) and high.period is None:
            source = self.input(high.name, [(0.0, high.b / value.a), (1.0, (high.a + high.b) / value.a)], True)
        elif isinstance(high, Sum) and len(high.inputs) == 1:
            entry = high.inputs[0]
            source = dict(entry, curve=[[x, round((y + high.constant) / value.a, 9)] for x, y in entry["curve"]])
        else:
            raise Unsupported("cvt over a compound reading")
        divisor = {k: source[k] for k in ("channel", "index", "curve", "extrapolate")}
        return Sum(0.0, [self.input(value.name, [(0.0, out_low), (1.0, out_high)], linear=value, divisor=divisor)])

    def sampled(self, text):
        """A Sum of one input sampled over the expression's one or two readings (SAMPLED_STEPS): CockpitB24D's waist
        camera rod, whose pitch range moves with the gun's azimuth. With two readings the input is a family of curves
        over the second (CockpitSecond), its readings at its rows."""
        try:
            tree = ast.parse(_python_ternaries(text), mode="eval")
        except SyntaxError:
            raise Unsupported(text[:60]) from None
        names = _sampled_names(self, tree)
        readings = sorted({(v[0], v[1]) for v in names.values()})
        if not readings or len(readings) > SAMPLED_READINGS:
            raise Unsupported("a sampled expression of %d readings" % len(readings))
        if any(channel not in SAMPLES or channel == RADIO_ABSOLUTE for channel, _ in readings):
            raise Unsupported("a sampled expression of an unsampled channel")
        literals = [float(m.group(0)) for m in JAVA_LITERAL.finditer(text)]
        grids = {reading: self.sample_grid(reading, names, literals) for reading in readings}
        code = compile(tree, "<cockpit>", "eval")
        scope = {"cvt": _java_cvt, "Math": _JavaMath}
        scope.update({k: v for k, v in self.constants.items() if k not in VARIABLES})

        def value(at):
            for name, (channel, index, scale, shift, _) in names.items():
                scope[name] = scale * at[(channel, index)] + shift
            return float(eval(code, {"__builtins__": {}}, scope))

        name_of = {}
        for name, (channel, index, _, _, _) in sorted(names.items()):
            name_of.setdefault((channel, index), name)
        if len(readings) == 1:
            reading = readings[0]
            curve = _thin(_refined(lambda x: value({reading: x}), grids[reading], SAMPLED_TOLERANCE / 2),
                          SAMPLED_TOLERANCE / 2)
            return Sum(0.0, [self.input(name_of[reading], curve)])
        # The order with fewer points wins; an order whose curves differ in shape is not a family.
        best = None
        for first, second in (readings, readings[::-1]):
            def row(y, first=first, second=second):
                return _thin(_refined(lambda x: value({first: x, second: y}), grids[first], SAMPLED_TOLERANCE / 4),
                             SAMPLED_TOLERANCE / 4)

            rows = self.refined_rows(row, grids[second])
            if rows is None:
                continue
            rows = self.thin_rows(rows)
            size = sum(len(curve) for _, curve in rows)
            if best is None or size < best[0]:
                best = (size, first, second, rows)
        if best is None:
            raise Unsupported("a sampled expression whose curves change shape")
        _, first, second, rows = best
        if self.variable(name_of[second])[4]:
            raise Unsupported("a smoothed second reading")
        entry = self.input(name_of[first], rows[0][1])
        del entry["curve"]  # the family's curves stand for it
        entry["second"] = {"channel": second[0], "index": second[1],
                           "curves": [{"at": round(y, 9), "curve": [[round(x, 9), round(v, 6)] for x, v in curve]}
                                      for y, curve in rows]}
        return Sum(0.0, [entry])

    def sample_grid(self, reading, names, literals):
        """Where one reading is sampled: SAMPLED_STEPS steps over its SAMPLES range, its SAMPLES, and where any of its
        names reads one of the expression's literals (a cvt's ends, a limit)."""
        channel = reading[0]
        low, high = min(SAMPLES[channel]), max(SAMPLES[channel])
        grid = set(SAMPLES[channel])
        grid.update(low + (high - low) * i / SAMPLED_STEPS for i in range(SAMPLED_STEPS + 1))
        for name, (named, index, scale, shift, _) in names.items():
            if (named, index) != reading or not scale:
                continue
            for literal in literals:
                for value in (literal, -literal):
                    at = (value - shift) / scale
                    if low <= at <= high:
                        grid.add(at)
        return sorted(round(x, 9) for x in grid)

    @staticmethod
    def refined_rows(row, grid):
        """[(y, row(y))] over grid, with a row put between two whose blend is off the one between them; None when the
        rows differ in their number of points."""
        rows = []
        for y0, y1 in zip(grid, grid[1:]):
            found = Parser.halved_rows(row, (y0, row(y0)), (y1, row(y1)), SAMPLED_SPLITS)
            if found is None:
                return None
            rows.extend(found)
        rows.append((grid[-1], row(grid[-1])))
        return rows

    @staticmethod
    def halved_rows(row, low, high, splits):
        middle = (low[0] + high[0]) / 2
        found = (middle, row(middle))
        if len(low[1]) != len(high[1]) or len(found[1]) != len(low[1]):
            return None
        if splits == 0 or Parser.blends(low, high, [found], SAMPLED_TOLERANCE / 2):
            return [low]
        first = Parser.halved_rows(row, low, found, splits - 1)
        second = Parser.halved_rows(row, found, high, splits - 1)
        if first is None or second is None:
            return None
        return first + second

    @staticmethod
    def blended(low, high, y):
        """The curve between two rows of a family at y, point by point (InstrumentCurveFamily)."""
        (y0, a), (y1, b) = low, high
        t = (y - y0) / (y1 - y0)
        return [(xa + (xb - xa) * t, va + (vb - va) * t) for (xa, va), (xb, vb) in zip(a, b)]

    @staticmethod
    def blends(low, high, rows, tolerance):
        """True when the blend of two rows is within tolerance of every row between them, at every point of both."""
        for y, curve in rows:
            blend = Parser.blended(low, high, y)
            for x, v in curve:
                if abs(_at(blend, x) - v) > tolerance:
                    return False
            for x, v in blend:
                if abs(_at(curve, x) - v) > tolerance:
                    return False
        return True

    @staticmethod
    def thin_rows(rows):
        """The fewest rows whose blend rebuilds every row within SAMPLED_TOLERANCE."""
        kept, start = [rows[0]], 0
        while start < len(rows) - 1:
            end = start + 1
            while end + 1 < len(rows) and Parser.blends(rows[start], rows[end + 1], rows[start + 1:end + 1],
                                                        SAMPLED_TOLERANCE / 2):
                end += 1
            kept.append(rows[end])
            start = end
        # Past either end the end curve holds, so an end row like its neighbour adds nothing.
        while len(kept) > 1 and kept[0][1] == kept[1][1]:
            kept.pop(0)
        while len(kept) > 1 and kept[-1][1] == kept[-2][1]:
            kept.pop()
        return kept

    def pressure(self, text):
        """The expression with each cvt input that is a pressure model replaced by a stand-in reading."""
        edits = []
        for call in re.finditer(r"\bcvt\(", text):
            spans = _call_arguments(text, call.end() - 1)
            if spans is None or any(begin <= call.start() < end for begin, end, _ in edits):
                continue
            begin, end = spans[0]
            found = il2_pressure.model(_normalize(text[begin:end]), self.pumps)
            if found is None:
                continue
            name = "pressure%d" % len(self.pressures)
            self.pressures[name] = found
            self.fields[name] = ("ModeledPressure", 0, 1.0, 0.0, 0)
            edits.append((begin, end, name))
        for begin, end, replacement in reversed(edits):
            text = text[:begin] + replacement + text[end:]
        return text

    def parse(self, text):
        text = self.expand(_gang(self.rewrite(self.pressure(text))))
        try:
            tree = ast.parse(text.strip(), mode="eval")
            value = self.total(self.evaluate(tree.body))
        except (SyntaxError, Unsupported) as error:
            try:
                value = self.sampled(text.strip())
            except Unsupported:
                if isinstance(error, SyntaxError):
                    raise Unsupported(text.strip()[:60]) from None
                raise error from None
        # A roll mixed with another reading is a broken gauge's swing in IL-2, not the instrument.
        channels = {i["channel"] for i in value.inputs}
        if "RollAttitude" in channels and len(channels) > 1:
            raise Unsupported("roll mixed with another reading")
        return value


def _sampled_names(parser, tree):
    """{name: (channel, index, scale, shift, ticks)} of the readings an expression names; Unsupported for anything but
    numbers, arithmetic, comparisons, ternaries, cvt and Math functions."""
    names = {}
    for node in ast.walk(tree):
        if isinstance(node, (ast.Expression, ast.BinOp, ast.UnaryOp, ast.Compare, ast.IfExp, ast.BoolOp, ast.Load,
                             ast.operator, ast.unaryop, ast.cmpop, ast.boolop, ast.Constant)):
            continue
        if isinstance(node, ast.Call):
            function = node.func
            if isinstance(function, ast.Name) and function.id == "cvt" and len(node.args) == 5:
                continue
            if isinstance(function, ast.Attribute) and getattr(function.value, "id", "") == "Math" \
                    and hasattr(_JavaMath, function.attr):
                continue
            raise Unsupported("a call in a sampled expression")
        if isinstance(node, ast.Attribute) and getattr(node.value, "id", "") == "Math":
            continue
        if isinstance(node, ast.Name):
            if node.id in ("cvt", "Math"):
                continue
            if node.id not in VARIABLES and node.id in parser.constants:
                continue
            tag = ENGINE_TAG.match(node.id)
            if node.id not in VARIABLES and node.id not in parser.fields and not (tag and tag.group(1) in VARIABLES):
                raise Unsupported(node.id)
            names[node.id] = parser.variable(node.id)
            continue
        raise Unsupported("%s in a sampled expression" % type(node).__name__)
    return names


def _smoothing(sidecar):
    """Per-variable smoothing ticks from the class's own low-pass fields."""
    fields = (sidecar.get("class") or {}).get("fields") or []
    return {f["field"]: f["smoothing"]["oldWeight"] for f in fields if f.get("smoothing")}


def _constants(sidecar):
    """Class fields set only to a literal, by their value: states the pilot toggles in IL-2 (the sight's sun filter,
    dimPosition), which our game keeps at the class's initial value. A stepped toggle (the export's `rest`: the
    Ki-84's dimmer, the A6M2's standby sight) takes the value its tick walks it to with the dimmer toggle off and the
    cockpit intact."""
    fields = (sidecar.get("class") or {}).get("fields") or []
    constants = {}
    for field in fields:
        if field.get("rest") is not None:
            constants[field["field"]] = float(field["rest"])
            continue
        if field.get("channels") or field.get("smoothing"):
            continue
        match = re.fullmatch(r"\s*(-?\d+(?:\.\d+)?)[fd]?\s*", field.get("raw") or "")
        if match:
            constants[field["field"]] = float(match.group(1))
    return constants


def _call_arguments(text, open_index):
    """The spans of a call's comma-separated arguments, whose opening '(' is at open_index; None when unbalanced."""
    spans, start, depth = [], open_index + 1, 0
    for position in range(open_index, len(text)):
        character = text[position]
        if character == "(":
            depth += 1
        elif character == ")":
            depth -= 1
            if depth == 0:
                spans.append((start, position))
                return spans
        elif character == "," and depth == 1:
            spans.append((start, position))
            start = position + 1
    return None


def _motion(parser, entry):
    """(turns, slides) of one chunkSetAngles or chunkSetLocate statement."""
    if entry["call"] == "chunkSetAngles":
        shifts, angles = [], sorted(((SLOTS.index(op["slot"]), op["raw"]) for op in entry["ops"]))
    else:
        if "xyz" not in entry:
            raise Unsupported("a chunkSetLocate the export kept no assignments of")
        shifts = sorted((int(i), raw) for i, raw in entry["xyz"].items())
        angles = sorted((int(i), raw) for i, raw in entry["ypr"].items())
    moved = []
    for axes, parts in ((SHIFT_AXES, shifts), ([AXES[s] for s in SLOTS], angles)):
        motions = []
        for slot, raw in parts:
            value = parser.parse(raw)
            if value.inputs or abs(value.constant) > 1e-9:
                motions.append({"axis": axes[slot], "offset": round(value.constant, 6), "inputs": value.inputs})
        moved.append(motions)
    return moved[1], moved[0]


def _field_reading(parser, record):
    """The VARIABLES-like tuple of a setNew field that is only a low-pass of one reading, else None.

    The class ticks such a field as old * old + source, divided or not; the same part of that update reaches our
    input with `old / (divisor - old)` ticks, exactly as (n * old + new) / (n + 1).
    """
    name = record.get("field") or ""
    smoothing = record.get("smoothing")
    if smoothing:
        if smoothing.get("sign") != "+":
            return None
        old, divisor, source = smoothing["oldWeight"], smoothing["divisor"], smoothing["input"]
    else:
        text = _normalize(record.get("raw") or "")
        divided = FILTER_DIVIDED.match(text)
        if divided:
            old, field = float(divided.group(1)), divided.group(2)
            source, divisor = divided.group(3), float(divided.group(4))
        else:
            plain = FILTER.match(text)
            if plain is None:
                return None
            old, field, source, divisor = float(plain.group(1)), plain.group(2), plain.group(3), 1.0
        if field != name:
            return None
    weight = divisor - old
    if weight <= 0.0:
        return None
    # Only one linear reading: noise, differences and branches are not one.
    try:
        tree = ast.parse(parser.rewrite(source).strip(), mode="eval")
        value = parser.evaluate(tree.body)
    except (SyntaxError, Unsupported):
        return None
    if not isinstance(value, Linear) or value.period is not None:
        return None
    channel, index, _, _, _ = parser.variable(value.name)
    return channel, index, value.a / weight, value.b / weight, old / weight


def _gang(text):
    """A gang switch's expression (GANG) as one engine's switch less twice the gang's; others unchanged."""
    match = GANG.match(text.strip())
    if match is None:
        return text
    rest, found = match.group(2), False
    for pattern, name, offset in GANG_SWITCHES:
        def swap(m, name=name, offset=offset):
            return "(%s_e%d - 2 * %s_all)" % (name, int(m.group(1)) + offset, name)
        rest, count = pattern.subn(swap, rest)
        found = found or count > 0
    return rest if found else text


def _terms(parser, node):
    """({(channel, index): factor}, constant) of a sum of readings, in channel units."""
    if isinstance(node, ast.Constant) and isinstance(node.value, (int, float)):
        return {}, float(node.value)
    if isinstance(node, ast.Name):
        if node.id not in VARIABLES and node.id not in parser.fields and not ENGINE_TAG.match(node.id):
            raise Unsupported(node.id)
        channel, index, scale, shift, _ = parser.variable(node.id)
        return {(channel, index): scale}, shift
    if isinstance(node, ast.UnaryOp) and isinstance(node.op, ast.USub):
        terms, constant = _terms(parser, node.operand)
        return {k: -v for k, v in terms.items()}, -constant
    if isinstance(node, ast.BinOp) and isinstance(node.op, (ast.Add, ast.Sub)):
        left, left_constant = _terms(parser, node.left)
        right, right_constant = _terms(parser, node.right)
        sign = -1.0 if isinstance(node.op, ast.Sub) else 1.0
        for key, value in right.items():
            left[key] = left.get(key, 0.0) + sign * value
        return {k: v for k, v in left.items() if abs(v) > 1e-12}, left_constant + sign * right_constant
    raise Unsupported(ast.dump(node)[:60])


# A bearing less the heading is the bearing off the nose; AnglesFork wraps it into -180..180 as these channels do.
RELATIVE = {("WaypointBearing", "Heading"): "WaypointDeviation", (RADIO_ABSOLUTE, "Heading"): "RadioCompassBearing"}
# A navigation branch the class writes a field or a part in: realistic navigation first, as our WaypointBearing reads
# the heading bug there (FlightNavigationComponent.WaypointBearing).
NAVIGATION_ORDER = {"standard": 0, None: 1, "realistic": 2}
# Under realistic navigation every waypoint helper returns the heading bug in compass degrees (Cockpit.getWaypoint).
WAYPOINT_HELPER = re.compile(r"\bwaypointAzimuth\w*\([^()]*\)")


def _angle_reading(parser, record):
    """The VARIABLES-like tuple of an AnglesFork field (class.angleFields record), else None."""
    source = _normalize(record.get("source") or "")
    if record.get("navigation") == "realistic":
        source = WAYPOINT_HELPER.sub("waypointAzimuth()", source)
    try:
        terms, constant = _terms(parser, ast.parse(parser.rewrite(source).strip(), mode="eval").body)
    except (SyntaxError, Unsupported):
        return None
    if len(terms) == 2:
        (first, a), (second, b) = sorted(terms.items(), key=lambda t: -t[1])
        channel = RELATIVE.get((first[0], second[0]))
        if channel is None or abs(a - 1.0) > 1e-9 or abs(b + 1.0) > 1e-9:
            return None
        key, factor = (channel, 0), 1.0
    elif len(terms) == 1:
        key, factor = next(iter(terms.items()))
        if key[0] == RADIO_ABSOLUTE:
            return None
    else:
        return None
    blend = record.get("blend")
    ticks = (1.0 - blend) / blend if blend and blend < 1.0 else 0.0
    return key[0], key[1], factor, constant, round(ticks, 3)


def _resolve_angles(parser, sidecar):
    """Binds the AnglesFork fields (setNew.<field>.setDeg): from the realistic-navigation branch when the class writes
    one there."""
    records = (sidecar.get("class") or {}).get("angleFields") or []
    by_field = {}
    for record in records:
        by_field.setdefault(record.get("field"), []).append(record)
    for name, found in by_field.items():
        if not name or name in VARIABLES or name in parser.fields:
            continue
        for record in sorted(found, key=lambda r: -NAVIGATION_ORDER.get(r.get("navigation"), 1)):
            reading = _angle_reading(parser, record)
            if reading is not None:
                parser.fields[name] = reading
                break


def _resolve_fields(parser, sidecar):
    """Binds the setNew fields that follow one reading, so rpm2, throttle1 or man1 reach their own input."""
    for record in (sidecar.get("class") or {}).get("fields") or []:
        name = record.get("field")
        if not name or name in VARIABLES or name in parser.fields:
            continue
        reading = _field_reading(parser, record)
        if reading is not None:
            parser.fields[name] = reading


def _signature(entry):
    """The statement with its engine indexes blanked, so its repeats per engine share one signature."""
    parts = [str(op.get("raw")) for op in entry.get("ops") or []]
    for key in ("xyz", "ypr"):
        parts.extend(str(value) for value in (entry.get(key) or {}).values())
    if entry.get("raw"):
        parts.append(str(entry["raw"]))
    return re.sub(r"engines\[\d+\]", "engines[#]", " ".join(parts))


def _parser(sidecar, guns=None):
    """The class's parser with its fields resolved, and the conditions read through it."""
    source = sidecar.get("class") or {}
    parser = Parser(source.get("tables") or {}, _smoothing(sidecar), _constants(sidecar), source.get("pumps"))
    _resolve_fields(parser, sidecar)
    _resolve_angles(parser, sidecar)
    _resolve_filters(parser, sidecar)
    parser.guns = dict(guns or {})
    return parser, il2_conditions.Conditions(parser.reading, parser.guns, source.get("toggles") or ())


def bindings(sidecar, guns=None):
    """({node: {"turns", "slides"}}, skipped {node: reason}). guns: {"gun[k]": weapon entry} (gun_entries)."""
    parser, conditions = _parser(sidecar, guns)
    variants = {}
    for entry in sidecar.get("instruments") or []:
        if entry.get("call") in ("chunkSetAngles", "chunkSetLocate"):
            variants.setdefault(entry["chunk"], []).append(entry)
    bound, skipped = {}, {}
    for node, entries in variants.items():
        if _uses_gates(entries):
            try:
                bound[node] = _gated(parser, conditions, entries)
                continue
            except (Unsupported, il2_conditions.Unsupported) as e:
                skipped[node] = str(e)
        # One statement written once per engine drives one gauge, so only its first engine is kept: a later engine
        # that becomes readable must not replace the binding the part already had.
        unique, seen = [], set()
        for entry in entries:
            signature = _signature(entry)
            if signature in seen:
                continue
            seen.add(signature)
            unique.append(entry)
        # The realistic-navigation statement is tried first (the loop below takes the last that binds).
        unique.sort(key=lambda e: NAVIGATION_ORDER.get(e.get("navigation"), 1))
        # A class may set a part in two branches (e.g. with and without radio navigation): the last one we can
        # express with an input wins. A pose from class constants only is the fallback, and so is the one literal
        # pose an unconditional statement of the instrument update holds (P-51 Z_Oxypres1 at 142.5).
        literal = len(unique) == 1 and not unique[0].get("guards") \
            and unique[0].get("method") == "reflectWorldToInstruments"
        fixed = None
        for entry in reversed(unique):
            parser.read_constant = False
            try:
                turns, slides = _motion(parser, entry)
                found = {"turns": turns, "slides": slides}
                if not any(m["inputs"] for m in turns + slides):
                    if (turns or slides) and (parser.read_constant or literal) and fixed is None:
                        fixed = found
                    raise Unsupported("no input")
                bound[node] = found
                skipped.pop(node, None)
                break
            except Unsupported as e:
                skipped[node] = str(e)
        if node not in bound and fixed is not None:
            bound[node] = fixed
            skipped.pop(node, None)
    return bound, skipped


def _resolve_filters(parser, sidecar):
    """Class fields that low-pass an expression the parser reads (`pictStage = 0.8 * pictStage + 0.1 *
    compressor`, a setNew field over a cvt): the field reads as that expression over (1 - a), smoothed by a / (1 - a)
    ticks."""
    source = sidecar.get("class") or {}
    for record in list(source.get("fields") or []) + list(source.get("filters") or []):
        name = record.get("field")
        if not name or name in VARIABLES or name in parser.fields or name in parser.macros:
            continue
        match = FIELD_FILTER.match(_normalize(record.get("raw") or ""))
        if match is None or match.group(2) != name:
            continue
        old = float(match.group(1))
        weight = 1.0 - old
        if weight <= 0.0:
            continue
        try:
            text = parser.expand(parser.rewrite(match.group(3)))
            parser.evaluate(ast.parse(text, mode="eval").body)
        except (SyntaxError, Unsupported):
            continue
        parser.macros[name] = "smooth((%s) / %r, %r)" % (text, round(weight, 9), round(old / weight, 6))


def gun_entries(sidecar, weapons=None, overrides=None):
    """{"gun[k]": weapon entry} of the class's gun hooks (`gun[4] = getGunByHookName("_CANNON01")`): the spec's weapon
    entry with that one fire point (fire point CANNON01), or the spec's cockpit.guns {"CANNON01": entry}."""
    by_hook = {}
    for i, weapon in enumerate(weapons or []):
        points = weapon.get("firePoints") or []
        if len(points) == 1:
            by_hook.setdefault(points[0].lstrip("_").upper(), i)
    for hook, entry in (overrides or {}).items():
        by_hook[hook.lstrip("_").upper()] = entry
    found = {}
    for array, indexes in ((sidecar.get("class") or {}).get("guns") or {}).items():
        for k, hook in indexes.items():
            entry = by_hook.get(hook.lstrip("_").upper())
            if entry is not None:
                found["%s[%s]" % (array, k)] = entry
    return found


def _raws(entry):
    parts = [op.get("raw") or "" for op in entry.get("ops") or []]
    for key in ("xyz", "ypr"):
        parts.extend((entry.get(key) or {}).values())
    return parts


def _uses_gates(entries):
    """Statements of one method whose branches the sidecar recorded, or whose value is a ternary: they are read as
    gated motions. Navigation branches keep their own order (NAVIGATION_ORDER)."""
    if len({e.get("method") for e in entries}) != 1 or any(e.get("navigation") for e in entries):
        return False
    if any("guards" in e and e["guards"] is None for e in entries):
        return False
    return any(e.get("guards") for e in entries) or any(il2_conditions.ternary(raw) for e in entries
                                                        for raw in _raws(e))


def _guard_terms(conditions, entry):
    terms = il2_conditions.TRUE
    for guard in entry.get("guards") or []:
        found = conditions.of(guard["condition"])
        terms = il2_conditions.conjoin(terms, il2_conditions.negate(found) if guard["negated"] else found)
    return terms


def _ordered_gates(conditions, entries):
    """[(entry, gate)] in source order: an entry's guards less those of the later ones, as the last write of a frame
    wins. Entries that never run are left out."""
    later, found = il2_conditions.FALSE, []
    for entry in reversed(entries):
        guard = _guard_terms(conditions, entry)
        gate = il2_conditions.conjoin(guard, il2_conditions.negate(later))
        later = il2_conditions.disjoin(later, guard)
        if gate:
            found.append((entry, gate))
    found.reverse()
    return found


def _branches(parser, conditions, raw, gate):
    """[(gate, value)] of one angle or shift: a ternary the parser cannot read is split into its two branches."""
    try:
        return [(gate, parser.parse(raw))]
    except Unsupported:
        found = il2_conditions.ternary(raw)
        if found is None:
            raise
    test, yes, no = found
    terms = conditions.of(test)
    out = []
    for branch_gate, text in ((il2_conditions.conjoin(gate, terms), yes),
                              (il2_conditions.conjoin(gate, il2_conditions.negate(terms)), no)):
        if branch_gate:
            out.extend(_branches(parser, conditions, text, branch_gate))
    return out


def _gated(parser, conditions, entries):
    """{"turns", "slides"} of a part set in branches: every statement's motions gated by when it is the one that
    holds."""
    turns, slides = [], []
    for entry, gate in _ordered_gates(conditions, entries):
        if entry["call"] == "chunkSetAngles":
            shifts, angles = [], sorted(((SLOTS.index(op["slot"]), op["raw"]) for op in entry["ops"]))
        else:
            if "xyz" not in entry:
                raise Unsupported("a chunkSetLocate the export kept no assignments of")
            shifts = sorted((int(i), raw) for i, raw in entry["xyz"].items())
            angles = sorted((int(i), raw) for i, raw in entry["ypr"].items())
        for axes, parts, into in ((SHIFT_AXES, shifts, slides), ([AXES[s] for s in SLOTS], angles, turns)):
            for slot, raw in parts:
                for terms, value in _branches(parser, conditions, raw, gate):
                    if value.inputs or abs(value.constant) > 1e-9:
                        motion = {"axis": axes[slot], "offset": round(value.constant, 6), "inputs": value.inputs}
                        into.append(il2_conditions.gate(motion, terms))
    if not any(m["inputs"] or "gate" in m for m in turns + slides):
        raise Unsupported("no input")
    return {"turns": turns, "slides": slides}


def _visibility(conditions, entries):
    """The clause terms under which the statements leave a part drawn."""
    shown = il2_conditions.FALSE
    for entry, gate in _ordered_gates(conditions, entries):
        shown = il2_conditions.disjoin(shown, il2_conditions.conjoin(gate, conditions.of(entry["raw"])))
    return shown


def _conditional_switch(conditions, entries):
    """A switch from the generic clause form: the first clause is its own window, the rest its conditions."""
    terms = _visibility(conditions, entries)
    if terms == il2_conditions.FALSE:
        raise Unsupported("never shown")
    if terms == il2_conditions.TRUE:
        raise Unsupported("always shown")
    clauses = il2_conditions.flat(terms)
    first = clauses[0]
    found = {"channel": first["channel"], "index": first["index"], "min": first["min"], "max": first["max"],
             "glow": 1.0}
    if len(clauses) > 1:
        found["conditions"] = clauses[1:]
    return found


def _scroll_texture_problem(rows, scrolled, name, axis):
    """Why the material's texture cannot scroll as IL-2's does, else None. Mat.set(11 | 12, v) adds v to the
    texture coordinate in units of the whole texture, so the material must sample its own texture, whole and repeating
    along the axis; one packed into an atlas page shows only the window it was cut to."""
    row = rows.get(name.lower())
    if row is None or not row.get("texture"):
        return "no texture"
    sharing = sorted(other["name"] for other in rows.values()
                     if other.get("texture") == row["texture"] and other["name"].lower() not in scrolled)
    if sharing:
        return "its texture %s is an atlas page shared with %s: the art atlas must keep it whole" % (
            row["texture"], sharing[0])
    wrap = row.get("wrap") or []
    if len(wrap) != len(TEXTURE_AXES) or wrap[TEXTURE_AXES.index(axis)] != "repeat":
        return "its texture does not repeat along %s" % axis
    return None


def material_offsets(sidecar, guns, materials):
    """([{material, axis, scale, inputs}], skipped {material: reason}) of the texture scrolls the class computes from a
    gun's rounds (CockpitBF_110C4B's drum counters); a material's `_night` twin scrolls with it. materials: the
    export's material rows.

    The offset is the class's own value per whole round, folded into one tile, with scale 1: IL-2 adds it to the
    texture coordinate in units of the texture, and the material keeps its texture whole (_scroll_texture_problem).
    Its sign flips on V: the export keeps IL-2's UVs, which count v down from the top row of the image (glTF's
    convention; the Bf 110's drum window at v 0.87..1.046 shows the 0 at the strip's bottom, and -0.1 a step moves
    it up to the 1), and the FBX import turns them into Unity's, which count up from the bottom row."""
    rows = {m["name"].lower(): m for m in materials}
    names = {m["name"].lower(): m["name"] for m in materials}
    records = (sidecar.get("class") or {}).get("materialOffsets") or []
    scrolled = set()
    for record in records:
        scrolled.update((record["material"].lower(), record["material"].lower() + "_night"))
    found, skipped = [], {}
    for record in records:
        name = record["material"]
        try:
            for material in (name, name + "_night"):
                if material.lower() in rows:
                    problem = _scroll_texture_problem(rows, scrolled, material, record["axis"])
                    if problem is not None:
                        raise Unsupported(problem)
            for guard in record.get("guards") or []:
                if not il2_conditions.NULL_CHECK.match(il2_conditions.normalize(guard["condition"])):
                    raise Unsupported("a scroll under " + guard["condition"][:60])
            text = " ".join(record["statements"] + [record["value"]])
            used = {(m.group(1), m.group(2)) for m in il2_conditions.ROUNDS.finditer(il2_conditions.normalize(text))}
            if len(used) != 1:
                raise Unsupported("a scroll of %d guns" % len(used))
            array, index = used.pop()
            key = "%s[%s]" % (array, index)
            if key not in guns:
                raise Unsupported("%s has no weapon entry" % key)
            pattern = re.compile(r"\b%s\[%s\]\.countBullets\(\)" % (array, index))
            numbers = [abs(float(n)) for n in re.findall(r"(?<![\w.])(\d+(?:\.\d+)?)", text)]
            count = int(min(max(numbers + [SCROLL_MIN_ROUNDS]) * 2, SCROLL_MAX_ROUNDS))
            sign = -1.0 if record["axis"] == "V" else 1.0
            values = [il2_conditions.wrap(sign * il2_conditions.run(record["statements"], record["value"], pattern, k))
                      for k in range(count + 1)]
        except (Unsupported, il2_conditions.Unsupported, SyntaxError, KeyError, ZeroDivisionError) as e:
            skipped[name] = str(e)
            continue
        entry = {"channel": "WeaponRounds", "index": guns[key], "curve": il2_conditions.staircase(values),
                 "extrapolate": False, "repeat": 0.0, "smoothTime": 0.0, "isAngle": False}
        for material in (name, name + "_night"):
            if material.lower() in names:
                found.append({"material": names[material.lower()], "axis": record["axis"], "scale": 1.0,
                              "inputs": [entry]})
    return found, skipped


def pressure_models(needles):
    """The cockpit's pressure models, taken out of the needles' inputs: equal ones are one entry, named after the first
    node that reads it, and each input names its entry."""
    models = []
    for needle in needles:
        for motion in needle["turns"] + needle["slides"]:
            for entry in motion["inputs"]:
                found = entry.pop("pressure", None)
                if found is None:
                    continue
                name = next((m["name"] for m in models if dict(m, name=None) == dict(found, name=None)), None)
                if name is None:
                    taken = {m["name"] for m in models}
                    name, count = needle["node"], 1
                    while name in taken:
                        count += 1
                        name = "%s_%d" % (needle["node"], count)
                    models.append(dict(found, name=name))
                entry["model"] = name
    return models


# The K-14 gyro gunsight (an aircraft class implementing TypeFighterAceMaker): the fixed reticle shows below mode 2, the
# gyro reticle and its six ring diamonds from mode 1 (CockpitP_51D20K14.reflectWorldToInstruments). The class sets the
# diamonds in a loop over numbered names, which the export cannot read, so they are written here: each slides along
# its chunk x by the ring offset.
GYRO_FIXED_RETICLE = "Z_Z_RETICLE"
GYRO_RETICLE = "Z_Z_RETICLE1"
GYRO_MARKS = tuple("Z_Z_AIMMARK%d" % n for n in range(1, 7))
# Between two whole modes.
GYRO_MODE_GAP = 0.5
GYRO_MODE_FIXED_AND_GYRO = 1


def gyro_sight(known):
    """({node: needle}, {node: switch}) of a K-14 cockpit's reticles and ring, for the nodes known (by lower name)."""
    needles, found = {}, {}
    fixed = known.get(GYRO_FIXED_RETICLE.lower())
    if fixed is not None:
        found[fixed] = {"channel": "SightMode", "index": 0, "min": -EVER,
                        "max": GYRO_MODE_FIXED_AND_GYRO + GYRO_MODE_GAP, "glow": 0.0}
    for name in (GYRO_RETICLE,) + GYRO_MARKS:
        node = known.get(name.lower())
        if node is None:
            continue
        found[node] = {"channel": "SightMode", "index": 0, "min": GYRO_MODE_FIXED_AND_GYRO - GYRO_MODE_GAP,
                       "max": EVER, "glow": 0.0}
        if name in GYRO_MARKS:
            ring = {"channel": "SightRing", "index": 0, "curve": [[0.0, 0.0], [1.0, 1.0]], "extrapolate": True,
                    "repeat": 0.0, "smoothTime": 0.0, "isAngle": False}
            needles[node] = {"turns": [], "slides": [{"axis": SHIFT_AXES[0], "offset": 0.0, "inputs": [ring]}]}
    return needles, found


# A lamp is a switch: a comparison becomes the window of channel values it lights. IL-2 lights a leg's lamp from the
# position reached and from the leg still being there, which GearState holds together, reading a lost leg as -1.
LAMP_EPSILON = 0.001
BROKEN_LEG = -1.0
GEAR_LEG_INDEX = {"l": 0, "r": 1, "c": 2}
GEAR_ALL_INDEX = 3
# The main legs' lamps light on the position alone, whatever flag the class adds to the equality.
GEAR_AT_MAIN = re.compile(r"fm\.CT\.getGear([LR])\(\) == ([\d.]+)")
# The tail or nose leg's equality, with its own flag or without.
GEAR_AT_CENTRE = re.compile(r"\s*fm\.CT\.getGearC\(\) == ([\d.]+)( && fm\.Gears\.cgear)?\s*\Z")
# The position below a threshold only while the leg is still there; a lost leg reads -1 in GearState.
GEAR_ABOVE = re.compile(r"\s*fm\.CT\.getGear([LRC])\(\) > ([\d.]+) && fm\.Gears\.([lrc])gear\s*\Z")
GEAR_BELOW = re.compile(r"\s*fm\.CT\.getGear([LRC])\(\) < ([\d.]+) \|\| !fm\.Gears\.([lrc])gear\s*\Z")
GEAR_COMPARISON = re.compile(r"\s*fm\.CT\.getGear(?:([LRC]))?\(\) (==|>|<) ([\d.]+)\s*\Z")
FLAP_COMPARISON = re.compile(r"\s*fm\.CT\.getFlap\(\) (==|>|<) ([\d.]+)\s*\Z")
FLAP_BAND = re.compile(r"\s*fm\.CT\.getFlap\(\) > ([\d.]+) && fm\.CT\.getFlap\(\) < ([\d.]+)\s*\Z")
# The bomb bay door switch's own lamp (CockpitB24D xBDoorsRed): the control, not the opening.
BAY_DOOR_LAMP = re.compile(r"\s*fm\.CT\.getBayDoor\(\) (==|>|<) ([\d.]+)\s*\Z")


def _window(comparison, at):
    """The [min, max] a lamp comparison lights at."""
    if comparison == ">":
        return at + LAMP_EPSILON, EVER
    if comparison == "<":
        return -EVER, at - LAMP_EPSILON
    return at - LAMP_EPSILON, at + LAMP_EPSILON


# CockpitB24D's propeller lamp: the pitch switch held toward the end the electric pitch already sits at.
PITCH_STOP = re.compile(r"\s*fm\.EI\.engines\[(\d+)\]\.getElPropPos\(\) <= 0\.0 && fm\.EI\.engines\[\1\]\.getControlPropDelta\(\) == -1"
                        r" \|\| fm\.EI\.engines\[\1\]\.getElPropPos\(\) >= 1\.0 && fm\.EI\.engines\[\1\]\.getControlPropDelta\(\) == 1"
                        r"\s*\Z")
SWITCH_ON = 0.5


# CockpitB24D_Bombardier's door lamp: the first half of the doors' travel, past a threshold.
BAY_DOOR_OPENING_LAMP = re.compile(r"\s*\(?\s*cvt\(aircraft\(\)\.getBayDoor\(\), 0\.0, ([\d.]+), 0\.0, 1\.0\)\s*\)? > ([\d.]+)\s*\Z")
# CockpitHE_111H6_Bombardier's door lamps read the door command.
BAY_DOOR_COMMAND_LAMP = re.compile(r"\s*fm\.CT\.BayDoorControl (>|<) ([\d.]+)\s*\Z")


def _lamp(text):
    match = BAY_DOOR_COMMAND_LAMP.match(text)
    if match:
        low, high = _window(match.group(1), float(match.group(2)))
        return "BombBayDoorSwitch", 0, low, high
    match = BAY_DOOR_OPENING_LAMP.match(text)
    if match:
        # cvt(door, 0, end, 0, 1) > at: the opening past at * end.
        low, high = _window(">", float(match.group(1)) * float(match.group(2)))
        return "BombBayDoor", 0, low, high
    match = BAY_DOOR_LAMP.match(text)
    if match:
        low, high = _window(match.group(1), float(match.group(2)))
        return "BombBayDoorSwitch", 0, low, high
    match = PITCH_STOP.match(text)
    if match:
        return "PitchStop", int(match.group(1)), SWITCH_ON, EVER
    match = re.search(r"fm\.EI\.engines\[(\d+)\]\.getControlMagnetos\(\) < ([\d.]+)", text)
    if match:
        return "MagnetoSwitch", int(match.group(1)), -EVER, float(match.group(2)) - LAMP_EPSILON
    match = GEAR_AT_MAIN.search(text)
    if match:
        at = float(match.group(2))
        index = GEAR_LEG_INDEX[match.group(1).lower()]
        return "GearPosition", index, at - LAMP_EPSILON, at + LAMP_EPSILON
    match = GEAR_AT_CENTRE.match(text)
    if match:
        at = float(match.group(1))
        channel = "GearState" if match.group(2) else "GearPosition"
        return channel, GEAR_LEG_INDEX["c"], at - LAMP_EPSILON, at + LAMP_EPSILON
    match = GEAR_ABOVE.match(text)
    if match and match.group(1).lower() == match.group(3).lower():
        at = float(match.group(2))
        # Above the threshold a present leg reads its own position, a lost one reads -1.
        if at >= BROKEN_LEG:
            return "GearState", GEAR_LEG_INDEX[match.group(1).lower()], at + LAMP_EPSILON, EVER
    match = GEAR_BELOW.match(text)
    if match and match.group(1).lower() == match.group(3).lower():
        at = float(match.group(2))
        if at > BROKEN_LEG:
            return "GearState", GEAR_LEG_INDEX[match.group(1).lower()], -EVER, at - LAMP_EPSILON
    match = GEAR_COMPARISON.match(text)
    if match:
        leg = (match.group(1) or "").lower()
        index = GEAR_LEG_INDEX[leg] if leg else GEAR_ALL_INDEX
        low, high = _window(match.group(2), float(match.group(3)))
        return "GearPosition", index, low, high
    match = FLAP_BAND.match(text)
    if match:
        low, high = float(match.group(1)), float(match.group(2))
        if low < high:
            return "FlapPosition", 0, low + LAMP_EPSILON, high - LAMP_EPSILON
    match = FLAP_COMPARISON.match(text)
    if match:
        low, high = _window(match.group(1), float(match.group(2)))
        return "FlapPosition", 0, low, high
    match = re.search(r"fm\.M\.fuel < ([\d.]+)", text)
    if match:
        return "Fuel", 0, -EVER, float(match.group(1)) - LAMP_EPSILON
    return None


# Share of the aircraft's health at which each IL-2 cockpit damage bit shows: our damage model has no cockpit hit
# locations, so the cockpit wears as the aircraft does. A spec switch overrides a node.
DAMAGE = {1: 0.75, 2: 0.35, 4: 0.6, 8: 0.6, 16: 0.55, 32: 0.55, 64: 0.45, 128: 0.5}
# Rounds a counter scroll is sampled over: twice its largest number, within these.
SCROLL_MIN_ROUNDS, SCROLL_MAX_ROUNDS = 50.0, 1000.0


def switches(sidecar, guns=None):
    """({node: switch} for lamps and damaged parts, {node: reason} skipped)."""
    found, skipped, damage = {}, {}, {}
    lamps = {}
    for entry in sidecar.get("instruments") or []:
        if entry.get("kind") != "visible":
            continue
        node = entry["chunk"]
        if entry.get("method") == "reflectWorldToInstruments":
            lamps.setdefault(node, []).append(entry)
            lamp = _lamp(re.sub(r"\b(\d+(?:\.\d+)?)f\b", r"\1", entry["raw"].replace("this.", "")))
            if lamp is None:
                skipped[node] = entry["raw"]
            else:
                channel, index, low, high = lamp
                previous = found.get(node)
                # A class may write one lamp twice, as a day and as a night variant; the position equality it already had
                # is the narrower reading of that leg, so a threshold lamp of the same leg does not replace it.
                if previous is not None and previous["channel"] == "GearPosition" and channel == "GearState":
                    continue
                found[node] = {"channel": channel, "index": index, "min": low, "max": high, "glow": 1.0}
        elif entry.get("method") == "reflectCockpitState" and entry.get("bit") in DAMAGE:
            # The first bit to be reached switches the node.
            at = DAMAGE[entry["bit"]]
            if node not in damage or at > damage[node][0]:
                damage[node] = (at, bool(entry["value"]))
    # A lamp in branches, or one no single comparison reads: the clause form.
    _, conditions = _parser(sidecar, guns)
    for node, entries in lamps.items():
        if node not in skipped and not any(e.get("guards") for e in entries):
            continue
        if any("guards" in e and e["guards"] is None for e in entries):
            continue
        try:
            found[node] = _conditional_switch(conditions, entries)
            skipped.pop(node, None)
        except (Unsupported, il2_conditions.Unsupported) as e:
            if node not in found:
                skipped[node] = str(e)
    for node, (at, appears) in damage.items():
        found[node] = {"channel": "Health", "index": 0, "min": -EVER if appears else at + 0.0001,
                       "max": at if appears else EVER, "glow": 0.0}
    return found, skipped
