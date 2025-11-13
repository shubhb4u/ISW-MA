public class BillToShipToTriggerHandler {
	public static void onBeforeInsert(List<Bill_To_Ship_To__c> newRecords) {
		//SplitAddressRecords(newRecords);
		setFields(newRecords);
	}

	public static void onAfterInsert(Map<Id, Bill_To_Ship_To__c> newRecords) {
		List<sObject> objUpdateList = new List<sObject>();
		List<sObject> objTempList = new List<sObject>();

		objTempList = updateBillToShipToSCs(newRecords.values(), null);
		if (objTempList != null && !objTempList.isEmpty()) {
			objUpdateList.addAll(objTempList);
		}

		objTempList = updateAccountBillToShipTo(newRecords.values());
		if (objTempList != null && !objTempList.isEmpty()) {
			objUpdateList.addAll(objTempList);
		}

		objTempList = uncheckFormerPrimaryRecords(
			newRecords,
			new Map<Id, Bill_To_Ship_To__c>()
		);
		if (objTempList != null && !objTempList.isEmpty()) {
			objUpdateList.addAll(objTempList);
		}

		if (!objUpdateList.isEmpty()) {
			//Calling queueable apex to perform the DML to ensure that synchronous transaction is optimised.
			QueueableRecordUpdate updateJob = new QueueableRecordUpdate(
				objUpdateList,
				true
			);
			// enqueue the job for processing
			ID jobID = System.enqueueJob(updateJob);
		}
	}

	public static void onAfterUpdate(
		Map<Id, Bill_To_Ship_To__c> newRecords,
		Map<Id, Bill_To_Ship_To__c> oldRecords
	) {
		List<sObject> objUpdateList = new List<sObject>();
		List<sObject> objTempList = new List<sObject>();

		objTempList = updateBillToShipToSCs(newRecords.values(), oldRecords);
		if (objTempList != null && !objTempList.isEmpty()) {
			objUpdateList.addAll(objTempList);
		}

		objTempList = updateAccountBillToShipTo(newRecords.values());
		if (objTempList != null && !objTempList.isEmpty()) {
			objUpdateList.addAll(objTempList);
		}

		objTempList = uncheckFormerPrimaryRecords(newRecords, oldRecords);
		if (objTempList != null && !objTempList.isEmpty()) {
			objUpdateList.addAll(objTempList);
		}

		objTempList = updateOrderProductAddresses(newRecords, oldRecords);
		if (objTempList != null && !objTempList.isEmpty()) {
			objUpdateList.addAll(objTempList);
		}

		if (!objUpdateList.isEmpty()) {
			//Calling queueable apex to perform the DML to ensure that synchronous transaction is optimised.
			QueueableRecordUpdate updateJob = new QueueableRecordUpdate(
				objUpdateList,
				true
			);
			// enqueue the job for processing
			ID jobID = System.enqueueJob(updateJob);
		}
	}

	private static List<sObject> uncheckFormerPrimaryRecords(
		Map<Id, Bill_To_Ship_To__c> newRecords,
		Map<Id, Bill_To_Ship_To__c> oldRecords
	) {
		Set<Id> parentAccounts = new Set<Id>();
		Map<Id, Bill_To_Ship_To__c> newPrimaryAddresses = new Map<Id, Bill_To_Ship_To__c>();

		// If new record and checked, or update and new is checked, check for other primary addresses.
		for (Bill_To_Ship_To__c address : newRecords.values()) {
			if (
				(address.Primary_Bill_To__c || address.Primary_Ship_To__c) &&
				HasPrimaryAddressChange(address, oldRecords)
			) {
				newPrimaryAddresses.put(address.id, address);
				parentAccounts.add(address.Account__c);
			}
		}

		if (parentAccounts.isEmpty()) {
			return null;
		}

		List<Bill_To_Ship_To__c> existingPrimaries = [
			SELECT Id, Primary_Bill_To__c, Primary_Ship_To__c, Account__c
			FROM Bill_To_Ship_To__c
			WHERE
				id NOT IN :newPrimaryAddresses.keyset()
				AND (Primary_Bill_To__c = TRUE
				OR Primary_Ship_To__c = TRUE)
				AND Account__c = :parentAccounts
		];

		if (existingPrimaries.isEmpty()) {
			return null;
		}

		for (Bill_To_Ship_To__c existingAddress : existingPrimaries) {
			for (Bill_To_Ship_To__c newAddress : newPrimaryAddresses.values()) {
				if (existingAddress.Account__c == newAddress.Account__c) {
					if (
						existingAddress.Primary_Ship_To__c == true &&
						newAddress.Primary_Ship_To__c == true
					) {
						existingAddress.Primary_Ship_To__c = false;
					} else if (
						existingAddress.Primary_Bill_To__c == true &&
						newAddress.Primary_Bill_To__c == true
					) {
						existingAddress.Primary_Bill_To__c = false;
					}
				}
			}
		}

		return existingPrimaries;
		/*if (!existingPrimaries.isEmpty()) {
			//Calling queueable apex to perform the DML to ensure that synchronous transaction is optimised.
			QueueableRecordUpdate updateJob = new QueueableRecordUpdate(
				existingPrimaries
			);
			// enqueue the job for processing
			ID jobID = System.enqueueJob(updateJob);
		}*/
	}

	private static Boolean HasPrimaryAddressChange(
		Bill_To_Ship_To__c newRecord,
		Map<Id, Bill_To_Ship_To__c> oldRecords
	) {
		/****************************************************************************
            Returns true if any potential change of primary exists.
        ****************************************************************************/

		Boolean hasChange = false;

		if (
			(oldRecords.isEmpty() == true) ||
			(oldRecords.isEmpty() == false &&
			newRecord.Primary_Ship_To__c !=
			oldRecords.get(newRecord.Id).Primary_Ship_To__c) ||
			(oldRecords.isEmpty() == false &&
			newRecord.Primary_Bill_To__c !=
			oldRecords.get(newRecord.Id).Primary_Bill_To__c)
		) {
			hasChange = true;
		}

		return hasChange;
	}

	private static List<sObject> updateAccountBillToShipTo(
		List<Bill_To_Ship_To__c> newRecords
	) {
		// If Billing or Shipping is set to primary, update account.
		List<Bill_To_Ship_To__c> primaryAddresses = new List<Bill_To_Ship_To__c>();
		Set<Id> accountIds = new Set<Id>();

		for (Bill_To_Ship_To__c address : newRecords) {
			if (
				address.Account__c != null &&
				(address.Primary_Bill_To__c || address.Primary_Ship_To__c)
			) {
				primaryAddresses.add(address);
				accountIds.add(address.Account__c);
			}
		}

		if (primaryAddresses.isEmpty())
			return null;

		Map<Id, Account> accounts = new Map<Id, Account>(
			[
				SELECT
					Id,
					BillingStreet,
					BillingCity,
					BillingState,
					BillingPostalCode,
					BillingCountry,
					Primary_Bill_To__c,
					ShippingStreet,
					ShippingCity,
					ShippingState,
					ShippingPostalCode,
					ShippingCountry,
					Primary_Ship_To__c
				FROM Account
				WHERE Id = :accountIds
			]
		);

		for (Bill_To_Ship_To__c address : primaryAddresses) {
			// Populate Account Address
			Account account = accounts.get(address.Account__c);
			if (account != null) {
				String s1 = address.Street_1__c != null
					? address.Street_1__c
					: '';
				String s2 = address.Street_2__c != null
					? address.Street_2__c
					: '';

				if (address.Primary_Bill_To__c) {
					account.BillingStreet = s1 + '\n' + s2;
					account.BillingCity = address.City__c != null
						? address.City__c
						: '';
					account.BillingState = address.State__c != null
						? address.State__c
						: '';
					account.BillingPostalCode = address.Zip_Postal_Code__c !=
						null
						? address.Zip_Postal_Code__c
						: '';
					account.BillingCountry = address.Country__c != null
						? address.Country__c
						: '';
					account.Primary_Bill_To__c = address.Id;
				}
				if (address.Primary_Ship_To__c) {
					account.ShippingStreet = s1 + '\n' + s2;
					account.ShippingCity = address.City__c != null
						? address.City__c
						: '';
					account.ShippingState = address.State__c != null
						? address.State__c
						: '';
					account.ShippingPostalCode = address.Zip_Postal_Code__c !=
						null
						? address.Zip_Postal_Code__c
						: '';
					account.ShippingCountry = address.Country__c != null
						? address.Country__c
						: '';
					account.Primary_Ship_To__c = address.Id;
				}
			}
		}

		return accounts.values();
		/*if (!accounts.values().isEmpty()) {
			//Calling queueable apex to perform the DML to ensure that synchronous transaction is optimised.
			QueueableRecordUpdate updateJob = new QueueableRecordUpdate(
				accounts.values()
			);
			// enqueue the job for processing
			ID jobID = System.enqueueJob(updateJob);
		}*/
	}

	private static List<sObject> updateOrderProductAddresses(
		Map<Id, Bill_To_Ship_To__c> newMap,
		Map<Id, Bill_To_Ship_To__c> oldMap
	) {
		Map<Id, Bill_To_Ship_To__c> updateMap = new Map<Id, Bill_To_Ship_To__c>();
		for (Bill_To_Ship_To__c btst : newMap.values()) {
			if (
				btst.Street_1__c != oldMap.get(btst.Id).Street_1__c ||
				btst.Street_2__c != oldMap.get(btst.Id).Street_2__c ||
				btst.City__c != oldMap.get(btst.Id).City__c ||
				btst.State__c != oldMap.get(btst.Id).State__c ||
				btst.Zip_Postal_Code__c !=
				oldMap.get(btst.Id).Zip_Postal_Code__c ||
				btst.Country__c != oldMap.get(btst.Id).Country__c
			)
				updateMap.put(btst.Id, btst);
		}

		if (updateMap.size() > 0) {
			List<OrderItem> ois = [
				SELECT
					Id,
					Order.Ship_To_Address__c,
					blng__TaxStreet__c,
					blng__TaxStreet2__c,
					blng__TaxCity__c,
					blng__TaxState__c,
					blng__TaxZipCode__c,
					blng__TaxCountry__c
				FROM OrderItem
				WHERE Order.Ship_To_Address__c IN :updateMap.keySet()
			];

			System.debug(ois);

			for (OrderItem oi : ois) {
				oi.blng__TaxStreet__c = updateMap.get(
						oi.Order.Ship_To_Address__c
					)
					.Street_1__c;
				oi.blng__TaxStreet2__c = updateMap.get(
						oi.Order.Ship_To_Address__c
					)
					.Street_2__c;
				oi.blng__TaxCity__c = updateMap.get(oi.Order.Ship_To_Address__c)
					.City__c;
				oi.blng__TaxState__c = updateMap.get(
						oi.Order.Ship_To_Address__c
					)
					.State__c;
				oi.blng__TaxZipCode__c = updateMap.get(
						oi.Order.Ship_To_Address__c
					)
					.Zip_Postal_Code__c;
				oi.blng__TaxCountry__c = updateMap.get(
						oi.Order.Ship_To_Address__c
					)
					.Country__c;
			}

			return ois;
			/*if (!ois.isEmpty()) {
				//Calling queueable apex to perform the DML to ensure that synchronous transaction is optimised.
				QueueableRecordUpdate updateJob = new QueueableRecordUpdate(
					ois,
					true
				);
				// enqueue the job for processing
				ID jobID = System.enqueueJob(updateJob);
			}*/
		}
		return null;
	}

	private static void setFields(List<Bill_To_Ship_To__c> newRecords) {
		for (Bill_To_Ship_To__c btst : newRecords) {
			btst.Account_Name_Text__c = btst.Account_Name__c;
		}
	}

	/*********************************************************************************************
    
    Method Name: updateBillToShipToSCs
    Purpose: Update BTST Address lookups on Active/Inactive Service contracts when 
    Primary Bill To or Primary Ship To is updated on a Partner Account. Runs for both INS and UPD
    
    This logic was initially in a flow but due to data heavy transactions, we moved it to Apex
    Original CCB for this: REQ-05385
    
    
    Author: Abhijeet Tiwari
    Created Date: March 30,2023 
    
    
    **********************************************************************************************/

	public static List<sObject> updateBillToShipToSCs(
		List<Bill_To_Ship_To__c> newRecords,
		Map<Id, Bill_To_Ship_To__c> mapOldRecords
	) {
		Set<Id> setPartnerAccountIds = new Set<Id>();
		Map<Id, List<Contract>> mapPartnerAccSCs = new Map<Id, List<Contract>>();
		List<Contract> lstServiceContractsUPD = new List<Contract>();

		for (Bill_To_Ship_To__c objBTST : newRecords) {
			// for BTST Insert
			if (mapOldRecords == null) {
				if (
					objBTST.Account_Record_Type__c == 'Partner' &&
					(objBTST.Primary_Bill_To__c || objBTST.Primary_Ship_To__c)
				)
					setPartnerAccountIds.add(objBTST.Account__c);
			}
			// for BTST update
			else {
				if (
					objBTST.Account_Record_Type__c == 'Partner' &&
					((objBTST.Primary_Bill_To__c &&
					objBTST.Primary_Bill_To__c !=
					mapOldRecords.get(objBTST.id).Primary_Bill_To__c) ||
					(objBTST.Primary_Ship_To__c &&
					objBTST.Primary_Ship_To__c !=
					mapOldRecords.get(objBTST.id).Primary_Ship_To__c))
				)
					setPartnerAccountIds.add(objBTST.Account__c);
			}
		}

		if (!setPartnerAccountIds.isEmpty()) {
			for (Contract objSC : [
				SELECT id, Partner_Account__c
				FROM Contract
				WHERE
					Partner_Account__c IN :setPartnerAccountIds
					AND (Contract_Status__c = 'Active'
					OR Contract_Status__c = 'InActive')
			]) {
				if (mapPartnerAccSCs.get(objSC.Partner_Account__c) == null) {
					List<Contract> lstSCs = new List<Contract>();
					lstSCs.add(objSC);
					mapPartnerAccSCs.put(objSC.Partner_Account__c, lstSCs);
				} else
					mapPartnerAccSCs.get(objSC.Partner_Account__c).add(objSC);
			}

			for (Bill_To_Ship_To__c objBTST : newRecords) {
				if (
					setPartnerAccountIds.contains(objBTST.Account__c) &&
					mapPartnerAccSCs.get(objBTST.Account__c) != null &&
					mapPartnerAccSCs.get(objBTST.Account__c).size() > 0
				) {
					for (
						Contract objSC : mapPartnerAccSCs.get(
							objBTST.Account__c
						)
					) {
						if (objBTST.Primary_Bill_To__c)
							objSC.Bill_To__c = objBTST.id;

						if (objBTST.Primary_Ship_To__c)
							objSC.Ship_To__c = objBTST.id;

						lstServiceContractsUPD.add(objSC);
					}
				}
			}

			return lstServiceContractsUPD;
			/*if (!lstServiceContractsUPD.isEmpty()) {
				//Calling queueable apex to perform the DML on service contracts to ensure that synchronous transaction is optimised.
				UpdateServiceContractsBTST updateJob = new UpdateServiceContractsBTST(
					lstServiceContractsUPD
				);
				// enqueue the job for processing
				ID jobID = System.enqueueJob(updateJob);
			}*/
		}
		return null;
	}
}