trigger ISW_OrderWebHookEventTrigger on ISW_Stripe_Payment_Event__e (after insert) {
    if (Trigger.isAfter && Trigger.isInsert) {
        ISW_OrderWebHookEventHandler.handleEvents(Trigger.new);
    }
}