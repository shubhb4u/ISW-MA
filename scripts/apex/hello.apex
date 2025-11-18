
Bill_To_Ship_To__c record = new Bill_To_Ship_To__c();
                record.Account__c = '001cX00000OqeOYQAZ';
                record.Primary_Bill_To__c = true;
                record.Primary_Ship_To__c = true;
            record.Country__c = 'United States';
            record.Country_Picklist__c = 'United States';
            record.Street_1__c = '7421 Frankford Road';
            record.City__c = 'Dallas';
            record.State__c = 'Texas';
            record.Zip_Postal_Code__c = '75252';

            insert record;