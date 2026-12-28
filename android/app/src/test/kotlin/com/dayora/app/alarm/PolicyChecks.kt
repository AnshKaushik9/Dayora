package com.dayora.app.alarm

class PolicyChecks {
    @org.junit.Test fun schedulingPolicy(){

        check(Policy.valid(2000,1000,5,300))
        check(!Policy.valid(1000,1000,5,300))
        check(!Policy.valid(2000,1000,6,300))
        check(!Policy.valid(2000,1000,5,0))
        check(Policy.accepts(4,4,"scheduled"))
        check(!Policy.accepts(4,3,"scheduled"))
        for(state in listOf("playing","stopped","cancelled","replaced","timedOut","posted"))
            check(!Policy.accepts(4,4,state))
        check(Policy.recovery(2000,1000)=="arming")
        check(Policy.recovery(1000,2000)=="missed")

    }

    @org.junit.Test fun openAppWaitsForDelivery(){
        for(late in listOf(0L,1L,477L,60000L)) check(Policy.delivering("scheduled",100000,100000+late))
        check(!Policy.delivering("scheduled",100000,99999))
        check(!Policy.delivering("scheduled",100000,160001))
        for(state in listOf("arming","blocked","starting","playing","posted","stopped","cancelled","missed"))
            check(!Policy.delivering(state,100000,100500))
    }

    @org.junit.Test fun permissionGates(){
        check(Policy.denial(false,true,true,false)=="notifications")
        check(Policy.denial(false,true,false,false)=="notifications")
        check(Policy.denial(true,false,true,true)=="exact")
        check(Policy.denial(true,false,false,false)=="exact")
        check(Policy.denial(true,false,false,true)==null)
        check(Policy.denial(true,true,true,false)==null)
    }
    @org.junit.Test fun exclusivePlayback(){
        check(Policy.playbackBusy(listOf("starting",null)))
        check(Policy.playbackBusy(listOf("posted","playing")))
        check(!Policy.playbackBusy(listOf("stopped","scheduled")))
    }
    @org.junit.Test fun snoozeAndTerminalStates(){
        check(Policy.snoozeAt(1000,5)==301000L)
        check(Policy.snoozeAt(1000,30)==1801000L)
        check(Policy.canAct("playing") && Policy.canAct("posted"))
        for(state in listOf("cancelled","stopped","snoozed","timedOut")){
            check(!Policy.canAct(state) && state !in Policy.live)
        }
    }
    @org.junit.Test fun endedDeliveriesAreAnnounced(){
        for(state in listOf("stopped","dismissed","timedOut","snoozed","completed")) check(Policy.announces(state))
        for(state in Policy.live + setOf("posting","cancelled","missed")) check(!Policy.announces(state))
    }
    @org.junit.Test fun acknowledgementBoundary(){
        check(Policy.acknowledged(7,8))
        check(Policy.acknowledged(8,8))
        check(!Policy.acknowledged(9,8))
    }
}
