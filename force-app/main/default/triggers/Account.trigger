trigger Account on Account  (before insert, before update, after insert, after update)  { 
    
    if (Utils.isAutomationDisabled() && UserInfo.getUserId() != '005f4000003iD7fAAE') {
        return;
    }
    
    if(UserInfo.getUserId() != '005f4000003iD7fAAE' || Test.isRunningTest())
    {
        if(Trigger.isBefore)
         {
            if (Trigger.isInsert) 
            {
                AccountTriggerHandler.onBeforeInsert(Trigger.new);
            }
            if (Trigger.isUpdate)
             {
                AccountTriggerHandler.onBeforeUpdate(Trigger.newMap, Trigger.oldMap);
             }
         }
     }
    if (Trigger.isAfter) 
    {
        if (Trigger.isInsert)
         {
           // AccountTriggerHandler.onAfterInsert(Trigger.newMap);
            AccountTriggerHelper.mappingAddressToLegacySourceAccount(trigger.new);
         }
         
        if (Trigger.isUpdate && UserInfo.getUserId() != '005f4000003iD7fAAE')
        {
            AccountTriggerHandler.onAfterUpdate(Trigger.newMap, Trigger.oldMap);
            //AccountTriggerHelper.mappingAddressToLegacySourceAccount(trigger.new);
        }
    }
    
    
}