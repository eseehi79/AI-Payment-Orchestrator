import { describe, it, expect, beforeEach } from 'vitest';
import { Clarinet, Tx, Chain, Account, types } from '@hirosystems/clarinet-js';

const CONTRACT_NAME = 'AI-Payment_Orchestrator';

describe('AI Payment Orchestrator Contract', () => {
  let chain;
  let accounts;
  let deployer, provider1, provider2, user1, user2;

  beforeEach(() => {
    chain = new Chain();
    accounts = chain.getAccounts();
    [deployer, provider1, provider2, user1, user2] = accounts;
  });

  describe('Provider Registration', () => {
    it('should allow new provider registration', () => {
      let block = chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'register-provider',
          [types.ascii('AI Service Provider 1')],
          provider1.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.ok(types.bool(true)));
      expect(block.receipts[0].events).toHaveLength(0);
    });

    it('should track provider information correctly', () => {
      // Register provider
      chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'register-provider',
          [types.ascii('AI Provider')],
          provider1.address
        )
      ]);

      // Check provider info
      let getProvider = chain.callReadOnlyFn(
        CONTRACT_NAME,
        'get-provider',
        [types.principal(provider1.address)],
        deployer.address
      );

      expect(getProvider.result).toEqual(
        types.some(types.tuple({
          name: types.ascii('AI Provider'),
          'reputation-score': types.uint(100),
          'total-services': types.uint(0),
          'is-verified': types.bool(false),
          'join-timestamp': types.uint(1)
        }))
      );
    });
  });

  describe('Service Creation', () => {
    beforeEach(() => {
      // Register provider before each test
      chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'register-provider',
          [types.ascii('Test Provider')],
          provider1.address
        )
      ]);
    });

    it('should allow registered provider to create service', () => {
      let block = chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'create-service',
          [
            types.ascii('GPT-4 API'),
            types.ascii('Advanced language model API service'),
            types.uint(1000), // 0.001 STX per request
            types.ascii('request')
          ],
          provider1.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.ok(types.uint(1)));
    });

    it('should prevent unregistered users from creating services', () => {
      let block = chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'create-service',
          [
            types.ascii('Unauthorized Service'),
            types.ascii('This should fail'),
            types.uint(500),
            types.ascii('request')
          ],
          user1.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.err(types.uint(102))); // err-unauthorized
    });

    it('should retrieve service information correctly', () => {
      // Create service
      chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'create-service',
          [
            types.ascii('Image Generation'),
            types.ascii('AI-powered image generation service'),
            types.uint(2000),
            types.ascii('image')
          ],
          provider1.address
        )
      ]);

      // Get service info
      let getService = chain.callReadOnlyFn(
        CONTRACT_NAME,
        'get-service',
        [types.uint(1)],
        deployer.address
      );

      expect(getService.result).toEqual(
        types.some(types.tuple({
          provider: types.principal(provider1.address),
          name: types.ascii('Image Generation'),
          description: types.ascii('AI-powered image generation service'),
          'price-per-unit': types.uint(2000),
          'unit-type': types.ascii('image'),
          'is-active': types.bool(true),
          'total-earnings': types.uint(0),
          'service-count': types.uint(0)
        }))
      );
    });
  });

  describe('Payment Processing', () => {
    beforeEach(() => {
      // Register provider and create service
      chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'register-provider',
          [types.ascii('Payment Test Provider')],
          provider1.address
        )
      ]);

      chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'create-service',
          [
            types.ascii('Test API'),
            types.ascii('Test service for payments'),
            types.uint(1000), // 0.001 STX per unit
            types.ascii('request')
          ],
          provider1.address
        )
      ]);
    });

    it('should allow users to deposit funds', () => {
      let block = chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'deposit-funds',
          [types.uint(10000000)], // 10 STX
          user1.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.ok(types.uint(10000000)));

      // Check user balance
      let balance = chain.callReadOnlyFn(
        CONTRACT_NAME,
        'get-user-balance',
        [types.principal(user1.address)],
        deployer.address
      );

      expect(balance.result).toEqual(types.uint(10000000));
    });

    it('should calculate payment breakdown correctly', () => {
      let breakdown = chain.callReadOnlyFn(
        CONTRACT_NAME,
        'calculate-payment-breakdown',
        [types.uint(1), types.uint(10)], // service 1, 10 units
        deployer.address
      );

      expect(breakdown.result).toEqual(
        types.ok(types.tuple({
          'total-amount': types.uint(10000), // 10 * 1000
          'platform-fee': types.uint(250),   // 2.5% of 10000
          'provider-payment': types.uint(9750) // 10000 - 250
        }))
      );
    });

    it('should create payment when user has sufficient balance', () => {
      // Deposit funds first
      chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'deposit-funds',
          [types.uint(50000)], // 0.05 STX
          user1.address
        )
      ]);

      // Create payment
      let block = chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'create-payment',
          [types.uint(1), types.uint(5)], // service 1, 5 units
          user1.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.ok(types.uint(1))); // payment ID 1
    });

    it('should reject payment when insufficient balance', () => {
      let block = chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'create-payment',
          [types.uint(1), types.uint(100)], // service 1, 100 units (too expensive)
          user1.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.err(types.uint(103))); // err-insufficient-funds
    });

    it('should complete payment when called by provider', () => {
      // Setup: deposit funds and create payment
      chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'deposit-funds',
          [types.uint(10000)],
          user1.address
        )
      ]);

      chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'create-payment',
          [types.uint(1), types.uint(5)],
          user1.address
        )
      ]);

      // Complete payment
      let block = chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'complete-payment',
          [types.uint(1)],
          provider1.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.ok(types.bool(true)));

      // Check payment status
      let payment = chain.callReadOnlyFn(
        CONTRACT_NAME,
        'get-payment',
        [types.uint(1)],
        deployer.address
      );

      let paymentData = payment.result.expectSome();
      expect(paymentData['status']).toEqual(types.ascii('completed'));
    });
  });

  describe('Admin Functions', () => {
    it('should allow owner to set platform fee', () => {
      let block = chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'set-platform-fee',
          [types.uint(500)], // 5%
          deployer.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.ok(types.uint(500)));

      // Verify fee was set
      let fee = chain.callReadOnlyFn(
        CONTRACT_NAME,
        'get-platform-fee-percentage',
        [],
        deployer.address
      );

      expect(fee.result).toEqual(types.uint(500));
    });

    it('should reject non-owner from setting platform fee', () => {
      let block = chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'set-platform-fee',
          [types.uint(300)],
          user1.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.err(types.uint(100))); // err-owner-only
    });

    it('should allow owner to pause contract', () => {
      let block = chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'pause-contract',
          [],
          deployer.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.ok(types.bool(true)));

      // Check if contract is paused
      let paused = chain.callReadOnlyFn(
        CONTRACT_NAME,
        'is-contract-paused',
        [],
        deployer.address
      );

      expect(paused.result).toEqual(types.bool(true));
    });

    it('should prevent actions when contract is paused', () => {
      // Pause contract
      chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'pause-contract',
          [],
          deployer.address
        )
      ]);

      // Try to register provider (should fail)
      let block = chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'register-provider',
          [types.ascii('Should Fail')],
          provider1.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.err(types.uint(107))); // err-invalid-status
    });
  });

  describe('Edge Cases', () => {
    it('should handle non-existent service lookup', () => {
      let service = chain.callReadOnlyFn(
        CONTRACT_NAME,
        'get-service',
        [types.uint(999)], // Non-existent service
        deployer.address
      );

      expect(service.result).toEqual(types.none());
    });

    it('should return zero for non-existent user balance', () => {
      let balance = chain.callReadOnlyFn(
        CONTRACT_NAME,
        'get-user-balance',
        [types.principal(user1.address)],
        deployer.address
      );

      expect(balance.result).toEqual(types.uint(0));
    });

    it('should prevent invalid amounts in deposits', () => {
      let block = chain.mineBlock([
        Tx.contractCall(
          CONTRACT_NAME,
          'deposit-funds',
          [types.uint(0)], // Zero amount
          user1.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.err(types.uint(104))); // err-invalid-amount
    });
  });
});