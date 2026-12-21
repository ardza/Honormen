extends RefCounted
## One simulated soldier (or siege engine / cart body). Plain data record owned
## by a Squad; deliberately not a Node. The UnitManager keeps dead ones around
## for a few seconds as corpses.

enum { IDLE, MOVING, FIGHTING, FIRING, BRACING, FLEEING, DEAD, WORKING }
const STATE_NAMES: Array[StringName] = [&"idle", &"moving", &"fighting", &"firing", &"bracing", &"fleeing",
	&"dead", &"working"]

var squad: Squad = null
var team: int = 0
var uid: int = 0
var slot: int = 0
var pos: Vector3
var prev_pos: Vector3
var vel: Vector3
var yaw: float = 0.0
var prev_yaw: float = 0.0
var speed: float = 0.0
var hp: float = 1.0
var max_hp: float = 1.0
var radius: float = 0.4
var state: int = IDLE
var cd: float = 0.0            # attack cooldown left
var target = null              # enemy Soldier being duelled
var near = null                # nearest enemy Soldier from the last neighbour scan
var push: Vector3              # cached separation velocity
var anim: float = 0.0          # attack / work animation progress 0..1 (0 = none)
var walk: float = 0.0          # walk-cycle phase (radians)
var knock: float = 0.0         # knocked down for this many seconds
var flinch: float = 0.0        # recoiling from a blow for this many seconds (visual)
var duel_n: int = 0            # enemies duelling this man this tick (rebuilt every tick)
var duel_prev: int = 0         # ... and last tick's total, read by the neighbour scan
var charged: bool = false      # already delivered this charge's impact
var hidden: bool = false       # garrisoned: untargetable
var leader: bool = false
var cx: int = -99999           # last walkable grid cell
var cz: int = -99999
var funnel: int = -1           # breadcrumb index followed after being blocked by an obstacle
var stuck: float = 0.0
# corpse bookkeeping (used by the manager after death)
var death_t: float = 0.0
var batch: int = 0
var color: Color
var shown: bool = true


func state_name() -> StringName:
	return STATE_NAMES[state]
