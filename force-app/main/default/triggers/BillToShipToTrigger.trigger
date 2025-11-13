trigger BillToShipToTrigger on Bill_To_Ship_To__c (after insert, after update, before insert, before update) 
{
   if(Trigger.isBefore)
    {
        if(Trigger.isInsert) BillToShipToTriggerHandler.onBeforeInsert(Trigger.new);
        //  pw_ccpro.CountryValidator2.Validate(Trigger.new, Trigger.oldMap);
    }
    
    if(Trigger.isAfter)
    {
        if(Trigger.isInsert) BillToShipToTriggerHandler.onAfterInsert(Trigger.newMap);
        if(Trigger.isUpdate) BillToShipToTriggerHandler.onAfterUpdate(Trigger.newMap, Trigger.oldMap);
    }
}