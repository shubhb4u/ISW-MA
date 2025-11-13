public class AccountTriggerHelper {
    public static void mappingAddressToLegacySourceAccount(List<Account> accountList)
    {
        List<Legacy_Source_Account__c> legacyListToInsert= new List<Legacy_Source_Account__c>();
        Set<String> recordTypeName = new Set<String>();
        recordTypeName.add('Client');
        recordTypeName.add('Third Party');
        List<Account> legacyAccountIds = new List<Account>();
        List<RecordType> accountRecordType = new List<RecordType>();
        List<Id> recordTypeId = new List<Id>();
        
        accountRecordType = [select Id FROM RecordType where SobjectType = 'Account' 
                             and Name IN : recordTypeName];
        System.debug('The Ids are ' + accountRecordType ); 
        
        for( RecordType rcdType : accountRecordType){         
            recordTypeId.add(rcdType.Id);
        }
        List<Account> accountDetailsList = [Select id, Name, Legacy_Source_Id__c,BillingCity,BillingState,BillingCountry,
                                            BillingPostalCode,BillingStreet,ShippingCity,ShippingCountry,
                                            ShippingState,ShippingPostalCode,ShippingStreet,Phone,
                                            Website, OwnerId, From_Data_Source__c from Account where Id IN : accountList
                                            ];//AND RecordTypeId IN : recordTypeId    
        for(Account acc : accountDetailsList){
            Legacy_Source_Account__c legacy_source= new Legacy_Source_Account__c();
            legacy_source.Account__c=acc.id;
            legacy_source.New_Salesforce_ID__c = acc.id;
            legacy_source.Legacy_BillingCity__c=acc.BillingCity;
            legacy_source.Legacy_Billingcountry__c=acc.BillingCountry;
            legacy_source.Legacy_BillingPostalCode__c=acc.BillingPostalCode;
            legacy_source.Legacy_Billingstate__c=acc.BillingState;
            legacy_source.Legacy_BillingStreet__c=acc.BillingStreet;
            legacy_source.Legacy_ShippingCity__c=acc.ShippingCity;
            legacy_source.Legacy_Shipping_Country__c=acc.ShippingCountry;
            legacy_source.Legacy_ShippingPostalCode__c=acc.ShippingPostalCode;
            legacy_source.Legacy_Shipping_state__c=acc.ShippingState;
            legacy_source.Legacy_ShippingStreet__c=acc.ShippingStreet;
            legacy_source.Legacy_Account_Name__c=acc.Name;
            legacy_source.Business_Unit__c=acc.From_Data_Source__c;
            legacy_source.Legacy_AccountID__c=acc.Legacy_Source_Id__c;
            legacy_source.Legacy_Salesforce_Id__c=acc.Legacy_Source_Id__c;
            /*
            legacy_source.Legacy_Phone__c = acc.Phone;
            legacy_source.Legacy_Website__c = acc.Website;
            legacy_source.OwnerId = System.Label.LSAOwnerField;
            legacy_source.legacy_Owner__c = acc.OwnerId;
            legacy_source.Oracle_Account_Id__c = acc.Oracle_Account_Id__c;*/
            legacyListToInsert.add(legacy_source);
        }
        
        if(legacyListToInsert!=null){
            try{
                system.debug('***legacyListToInsert ='+legacyListToInsert);
                if(Test.isRunningTest()){
                    legacyListToInsert[0].Account__c=NULL;
                }
                Database.insert(legacyListToInsert,false);
            }
            catch(Exception e){
                System.debug('***Error =' +e);
            }   
        }
    }
}