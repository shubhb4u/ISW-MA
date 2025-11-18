public without sharing class ISW_SelfRegistrationProcess {
    
    public class SignUpWrapper {
        @AuraEnabled public String firstName {get;set;}
        @AuraEnabled public String lastName {get;set;}
        @AuraEnabled public String email {get;set;}
        @AuraEnabled public String companyName {get;set;}
        @AuraEnabled public String cartId {get;set;} 
    }

    @AuraEnabled
    public static String selfRegistration(SignUpWrapper data) {
        String source = 'ECOMM';
        String fName = data.firstName;
        String lName = data.lastName;
        String email = data.email;
        String company = data.companyName;
        String cartId = data.cartId;

        Map<String, Object> request = new Map<String, Object>();
        request.put('fName', fName);
        request.put('lName', lName);
        request.put('email', email);
        request.put('source', source);
        request.put('company', company);
        request.put('cartId', cartId);

        String responseString;
        String returnMessage;
        String accountId = null;
        String userId = null;

        try {
            // Serialize request to JSON
            responseString = JSON.serialize(request);

            // Call external handler
            String serviceResponse = PortalMgmtServiceHandler.registerUser(responseString);

            // Parse JSON response
            Map<String, Object> jsonMap = (Map<String, Object>) JSON.deserializeUntyped(serviceResponse);
            String result = (String) jsonMap.get('result');
            accountId = (String) jsonMap.get('accountId');
            userId = (String) jsonMap.get('userId');

            // Handle different response cases
            if ('User_Exists'.equals(result)) {
                returnMessage = 'User Already Registered';
            } else if ('User_Created'.equals(result)) {
                returnMessage = 'User Registration Successful';
                updateCartOwnership(cartId, userId, accountId);
            } else {
                returnMessage = 'User Registration Failed';
            }

            enableAsBuyer(accountId, userId);
            assingBuyerPermission(userId);

        } catch (Exception e) {
            createErrorLog(
                'ISW_SelfRegistrationProcess.selfRegistration',
                'User/Account',
                'Email: ' + email + ' | AccountId: ' + accountId + ' | UserId: ' + userId + ' | CartId: ' + cartId,
                e
            );
            returnMessage = 'An unexpected error occurred during registration.';
        }

        return returnMessage;
    }

    private static void enableAsBuyer(String accId, String userId) { 
        try {
            Account[] Acc = [SELECT Id, Name FROM Account WHERE Id =:accId LIMIT 1];
        
            if(Acc != null && Acc.size() > 0) {
                Account custAcc = Acc[0];
                
                createBuyerAccount(custAcc);
                createBuyerGroupMember(custAcc);
                updateAccountRequiredDatas(custAcc, userId);
            }
        } catch (Exception e) {
            createErrorLog(
                'ISW_SelfRegistrationProcess.enableAsBuyer',
                'Account',
                'AccountId: ' + accId + ' | UserId: ' + userId,
                e
            );
            throw e;
        }
    }

    @future
    private static void assingBuyerPermission(String userId) {
        try {
            List<PermissionSetAssignment> psaList = [SELECT Id, AssigneeId 
                                                      FROM PermissionSetAssignment 
                                                      WHERE AssigneeId =:userId 
                                                      AND PermissionSet.Name = 'B2BBuyer'];
            
            if(psaList == null || psaList.size() == 0) {
                PermissionSetAssignment psa = new PermissionSetAssignment();
                psa.PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'B2BBuyer'].Id;
                psa.AssigneeId = userId;
                insert psa;
            }
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_SelfRegistrationProcess.assingBuyerPermission',
                'PermissionSetAssignment',
                'UserId: ' + userId,
                e
            );
        }
    }
    
    private static void updateCartOwnership(String cartId, String userId, String accId) {
        try {
            WebCart[] cart = [SELECT Id, OwnerId, AccountId FROM WebCart WHERE Id =:cartId];

            if(cart != null && cart.size() > 0) {
                cart[0].OwnerId = userId;
                cart[0].AccountId = accId;
                update cart;
            }
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_SelfRegistrationProcess.updateCartOwnership',
                'WebCart',
                'CartId: ' + cartId + ' | UserId: ' + userId + ' | AccountId: ' + accId,
                e
            );
            throw e;
        }
    }

    private static void createBuyerAccount(Account acc) {
        try {
            BuyerAccount[] existing = [SELECT Id FROM BuyerAccount WHERE BuyerId = :acc.Id LIMIT 1];
            
            if (existing != null && existing.size() > 0) {
                return;
            } else {
                BuyerAccount buyAcc = new BuyerAccount();
                buyAcc.Name = acc.Name;
                buyAcc.BuyerId = acc.Id;
                buyAcc.IsActive = true;
                insert buyAcc;
            }
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_SelfRegistrationProcess.createBuyerAccount',
                'BuyerAccount',
                'AccountId: ' + acc.Id,
                e
            );
            throw e;
        }
    }

    private static void createBuyerGroupMember(Account acc) {
        try {
            BuyerGroupMember[] existing = [SELECT Id FROM BuyerGroupMember WHERE BuyerId = :acc.Id LIMIT 1];
            
            if (existing != null && existing.size() > 0) {
                return;
            } else {
                BuyerGroupMember buyerGrpMem = new BuyerGroupMember();
                buyerGrpMem.BuyerId = acc.Id;
                buyerGrpMem.BuyerGroupId = '0ZIcX0000001IqvWAE';
                insert buyerGrpMem;
            }
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_SelfRegistrationProcess.createBuyerGroupMember',
                'BuyerGroupMember',
                'AccountId: ' + acc.Id,
                e
            );
            throw e;
        }
    }
    
    private static void updateAccountRequiredDatas(Account Acc, Id userId){
        try {
            Acc.Product_Family__c = 'Jet';
            Acc.Product_Line__c = 'Jet Reports';
            Acc.Payment_Terms__c = 'Net 30';
            // Acc.BMI_SF_NS__NetSuiteID__c = '14550713';
            
            update Acc;
            
            // Send Account to NetSuite
            NetSuiteIntegrationHelper.sendAccountsToNetSuite(new Set<Id>{Acc.Id});
            
            // Send Contact to NetSuite AFTER account is updated
            if (userId != null) {
                List<User> userList = [SELECT contactId FROM User WHERE Id =:userId LIMIT 1];
                Id conId = userList[0].contactId;
                Contact con = [Select Id, Invoice_Delivery__c from Contact where Id =:conId limit 1 ];
                con.Invoice_Delivery__c = true;
                update con;
                
                if (!userList.isEmpty() && userList[0].contactId != null) {
                    NetSuiteIntegrationHelper.sendContactsToNetSuite(new Set<Id>{userList[0].contactId});
                }
            }
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_SelfRegistrationProcess.updateAccountRequiredDatas',
                'Account',
                'AccountId: ' + Acc.Id + ' | UserId: ' + userId,
                e
            );
            throw e;
        }
    }

    

    @AuraEnabled
    public static Map<String, Object> verifyRecaptcha(String token) {
        Map<String, Object> responseMap = new Map<String, Object>{'success' => false};

        try {
            if (String.isBlank(token)) {
                responseMap.put('message', 'Missing token');
                return responseMap;
            }

            HttpRequest req = new HttpRequest();
            req.setEndpoint('https://www.google.com/recaptcha/api/siteverify');
            req.setMethod('POST');
            req.setHeader('Content-Type', 'application/x-www-form-urlencoded');

            String secretKey = '6LdGFOErAAAAAE1iTFdmRIKKgge5ObLhAv8fPWiH';
            req.setBody('secret=' + EncodingUtil.urlEncode(secretKey, 'UTF-8') +
                        '&response=' + EncodingUtil.urlEncode(token, 'UTF-8'));

            Http http = new Http();
            HttpResponse res = http.send(req);

            if (res.getStatusCode() == 200) {
                Map<String, Object> parsed = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                responseMap.put('success', parsed.get('success'));
                responseMap.put('parsed', parsed);
            } else {
                responseMap.put('message', 'HTTP error: ' + res.getStatusCode());
                
                // Log non-200 responses
                Exception httpException = new CalloutException('Recaptcha API returned status ' + res.getStatusCode());
                createErrorLog(
                    'ISW_SelfRegistrationProcess.verifyRecaptcha',
                    'Recaptcha_API',
                    'Status: ' + res.getStatusCode() + ' | Response: ' + res.getBody(),
                    httpException
                );
            }
            
        } catch (Exception e) {
            createErrorLog(
                'ISW_SelfRegistrationProcess.verifyRecaptcha',
                'Recaptcha_API',
                'Token present: ' + String.isNotBlank(token),
                e
            );
            responseMap.put('message', 'Exception: ' + e.getMessage());
        }

        return responseMap;
    }

    /**
     * @description Creates an error log record in Apex_Job_Error__c
     * @param jobName The name of the method/job where error occurred
     * @param objectName The Salesforce object being processed
     * @param recordIds Comma-separated string of record IDs that failed
     * @param ex The exception that was caught
     */
    private static void createErrorLog(String jobName, String objectName, String recordIds, Exception ex) {
        try {
            String errorMessage = 'An exception was caught @ ' + System.now().format('yyyy-MM-dd HH:mm:ss') + '\n';
            errorMessage += 'Below is the exception information:\n';
            errorMessage += '--------------------------------------------------------------------------\n';
            errorMessage += 'Exception Message:\n' + ex.getMessage() + '\n';
            errorMessage += '--------------------------------------------------------------------------\n';
            errorMessage += 'Exception Cause:\n' + (ex.getCause() != null ? String.valueOf(ex.getCause()) : 'null') + '\n';
            errorMessage += '--------------------------------------------------------------------------\n';
            errorMessage += 'Exception Type:\n' + ex.getTypeName() + '\n';
            errorMessage += '--------------------------------------------------------------------------\n';
            errorMessage += 'Exception Line:\n' + ex.getLineNumber() + '\n';
            errorMessage += '--------------------------------------------------------------------------\n';
            errorMessage += 'Exception Stack Trace:\n' + ex.getStackTraceString() + '\n';
            errorMessage += '--------------------------------------------------------------------------';
            
            String errorSnippet = ex.getMessage();
            if (errorSnippet != null && errorSnippet.length() > 255) {
                errorSnippet = errorSnippet.substring(0, 252) + '...';
            }
            
            Apex_Job_Error__c errorLog = new Apex_Job_Error__c();
            errorLog.Job_Name__c = jobName;
            errorLog.Object_Name__c = objectName;
            errorLog.Error_Message__c = errorMessage;
            errorLog.Error_Snippet__c = errorSnippet;
            errorLog.Ids_With_Errors__c = recordIds;
            // errorLog.Additional_Ids__c = recordIds;
            
            insert errorLog;
            
            System.debug('✅ Error log created: ' + errorLog.Id);
            
        } catch (Exception logException) {
            System.debug('❌ Failed to create error log: ' + logException.getMessage());
        }
    }
}