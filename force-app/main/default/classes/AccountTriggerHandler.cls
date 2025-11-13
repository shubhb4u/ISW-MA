public class AccountTriggerHandler {
	public static void onBeforeInsert(List<Account> newRecords) {
		setAccountDefaults(newRecords);
	}

	public static void onAfterInsert(Map<ID, Account> newRecordMap) {
		// AccountTriggerHelper.mappingAddressToLegacySourceAccount(newRecordMap.values());
	}

	public static void onBeforeUpdate(
		Map<ID, Account> newRecordMap,
		Map<ID, Account> oldRecordMap
	) {
	}

	public static void onAfterUpdate(
		Map<ID, Account> newRecordMap,
		Map<ID, Account> oldRecordMap
	) {
		reassignOpps(newRecordMap, oldRecordMap);
		updateCommunityUsers(newRecordMap, oldRecordMap);
		//updateEnvironmentPartners(newRecordMap, oldRecordMap);
	}

	private static void setAccountDefaults(List<Account> accts) {
		for (Account acct : accts) {
			// If not a migrated account, set type to prospect
			if (acct.Original_Account_ID__c == null && acct.Type == null) {
				acct.Type = 'Prospect';
			}
		}
	}

	private static void reassignOpps(
		Map<ID, Account> newRecordMap,
		Map<ID, Account> oldRecordMap
	) {
		// List of owner fields to check to change opp ownership
		List<String> acctOwnerFieldsToCheck = new List<String>{
			'Account_Owner_Global__c',
			'Account_Owner_Hubble__c'
		};
		Set<Id> acctIdsToCheck = new Set<Id>();
		Set<Id> ownerIdsToCheck = new Set<Id>();
		Map<Id, Map<Id, Id>> mAcctToOwnerChange = new Map<Id, Map<Id, Id>>();

		for (Account acct : newRecordMap.values()) {
			mAcctToOwnerChange.put(acct.Id, new Map<Id, Id>());
			for (String thefield : acctOwnerFieldsToCheck) {
				Id oldOwner = (Id) oldRecordMap.get(acct.Id).get(theField);
				Id newOwner = (Id) acct.get(theField);

				// If owner field changed, add to map
				if (oldOwner != newOwner) {
					acctIdsToCheck.add(acct.Id);
					ownerIdsToCheck.add(oldOwner);
					mAcctToOwnerChange.get(acct.Id).put(oldOwner, newOwner);
				}
			}
		}

		// If no owners changed, we're done'
		if (acctIdsToCheck.isEmpty()) {
			return;
		}

		// Get all opps that may need to be reassigned
		List<Opportunity> oppsToReassign = [
			SELECT Id, OwnerId, AccountId
			FROM Opportunity
			WHERE AccountId = :acctIdsToCheck AND OwnerId = :ownerIdsToCheck
		];

		for (Opportunity opp : oppsToReassign) {
			// Get reassign map
			Map<Id, Id> reassignMap = mAcctToOwnerChange.get(opp.AccountId);

			// If the opp should be reassigned, change to new owner
			if (reassignMap.containsKey(opp.OwnerId)) {
				opp.OwnerId = reassignMap.get(opp.OwnerId);
			}
		}

		update oppsToReassign;
	}

	private static void updateCommunityUsers(
		Map<ID, Account> newRecordMap,
		Map<ID, Account> oldRecordMap
	) {
		Set<Id> acctIds = new Set<Id>();

		for (Account acct : newRecordMap.values()) {
			if (
				acct.Has_Community_Privacy_Agreement__c !=
				oldRecordMap.get(acct.Id).Has_Community_Privacy_Agreement__c
			) {
				acctIds.add(acct.Id);
			}
		}

		if (acctIds.isEmpty()) {
			return;
		}

		List<User> portalUsers = [
			SELECT
				Id,
				AccountId,
				ProfileId,
				FirstName,
				LastName,
				CommunityNickname,
				CompanyName,
				ContactId
			FROM User
			WHERE AccountId = :acctIds
		];

		update UserTriggerHandler.assignCommunityUserAlias(portalUsers);
	}

	public static Set<Id> uORAProcessed = new Set<Id>();

	public static void updateOpenRenewableAmount(
		List<Contract> updatedContracts
	) {
		Set<Id> acctIds = new Set<Id>();

		for (Contract sc : updatedContracts) {
			if (sc.AccountId != null && !uORAProcessed.contains(sc.AccountId)) {
				acctIds.add(sc.AccountId);
				uORAProcessed.add(sc.AccountId);
			}
		}

		if (!acctIds.isEmpty()) {
			if (Utils.isAsync()) {
				updateOpenRenewableAmountSync(acctIds);
			}
			else {
				updateOpenRenewableAmountAsync(acctIds);
                
			}
		}
	}

	@future
	public static void updateOpenRenewableAmountAsync(Set<Id> acctIds) {
		updateOpenRenewableAmountSync(acctIds);
	}

	public static void updateOpenRenewableAmountSync(Set<Id> acctIds) {
		List<Account> updateList = new List<Account>();
		// Build map of Currency Codes to Conversion Rates
		List<CurrencyType> currencyTypes = [
			SELECT Id, IsoCode, ConversionRate
			FROM CurrencyType
		];

		Map<String, CurrencyType> mCurrencyTypes = new Map<String, CurrencyType>();

		for (CurrencyType ct : currencyTypes) {
			mCurrencyTypes.put(ct.ISOCode, ct);
		}

		Map<Id, Account> mAccts = new Map<Id, Account>(
			[
				SELECT Id, Open_Renewable_Value__c, CurrencyIsoCode
				FROM Account
				WHERE Id = :acctIds
			]
		);

		AggregateResult[] groupedResults = [
			SELECT AccountId, SUM(TotalPrice__c) total
			FROM Contract
			WHERE Contract_Status__c = 'Active' AND AccountId = :acctIds
			GROUP BY AccountId
		];
        System.debug('groupedResults ' + groupedResults);
        System.debug('AccountIds ' + acctIds);

        if(groupedResults.size() > 0) {            
        
		for (AggregateResult ar : groupedResults) {
			Id acctId = (Id) ar.get('AccountId');
            System.debug('Account id '+ acctId);
			Account updateAccount = mAccts.get(acctId);
            System.debug('update account '+ updateAccount);
			// Aggregate queries get currency amounts in the Default Currency, so we need to convert it to the Account's currency
			Decimal totalAmount = 0;
            if(ar.get('total') != null) {
                totalAmount = (Decimal) ar.get('total');
            }
                
            System.debug('Total amount '+ totalAmount);
			String currencyCode = mAccts.get(acctId).CurrencyISOCode;
			Decimal convertedAmount =
				totalAmount * mCurrencyTypes.get(currencyCode).ConversionRate;
			if (updateAccount.Open_Renewable_Value__c != convertedAmount) {
				updateAccount.Open_Renewable_Value__c = convertedAmount;
				updateList.add(updateAccount);
			}
		}
            }
		if (!updateList.isEmpty()) {
			update updateList;
		}
	}

	// Process builder issue workaround not needed anymore
	/*private static void updateEnvironmentPartners(Map<Id, Account> newRecordMap, Map<Id, Account> oldRecordMap) {
		Map<Id, I d> mAcctToPartnerAcct = new Map<Id, Id>();
		for (Account acct : newRecordMap.values()) {
			if (oldRecordMap != null && acct.Partner_Account__c != oldRecordMap.get(acct.Id).Partner_Account__c) {
				mAcctToPartnerAcct.put(acct.Id, acct.Partner_Account__c);
			}
		}
		
		if (mAcctToPartnerAcct.isEmpty()) {
			return;
		}
		
		/List<Environment__c> environments = [SELECT Id, Account__c FROM Environment__c WHERE Account__c =: mAcctToPartnerAcct.keySet()];
		
		for (Environment__c env : environments) {
			env.PartnerAccount__c = mAcctToPartnerAcct.get(env.Account__c);
		}
		
		update environments;
	}*/
}