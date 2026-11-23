// SPDX-License-Identifier: MIT
pragma solidity ^0.8.15;

import {Test} from "forge-std/Test.sol";
import {CertManager} from "../src/CertManager.sol";
import {P384Verifier} from "../src/P384Verifier.sol";
import {Asn1Decode, Asn1Ptr, LibAsn1Ptr} from "../src/Asn1Decode.sol";

contract CertManagerHarnessLocal is CertManager {
    using Asn1Decode for bytes;

    constructor() CertManager(new P384Verifier(), msg.sender, msg.sender) {}

    function verifyBasicConstraints(bytes memory der, bool ca) external pure returns (int64) {
        return _verifyBasicConstraintsExtension(der, der.root(), ca);
    }

    function verifyExtensions(bytes memory der, bool ca) external pure returns (int64) {
        return _verifyExtensions(der, der.root(), ca);
    }
}

contract BasicConstraintsRegressionTest is Test {
    CertManagerHarnessLocal internal harness;

    function setUp() public {
        harness = new CertManagerHarnessLocal();
    }

    /// 1. Omitted cA: Empty sequence hex"3000"
    /// Leaf context (ca = false): accepted as client cert with maxPathLen = -1
    function test_OmittedCA_AcceptedForLeaf() public view {
        int64 pathLen = harness.verifyBasicConstraints(hex"3000", false);
        assertEq(pathLen, -1);
    }

    /// Omitted cA: Empty sequence hex"3000"
    /// CA context (ca = true): must revert with InvalidBasicConstraints
    function test_OmittedCA_RejectsForCA() public {
        vm.expectRevert(CertManager.InvalidBasicConstraints.selector);
        harness.verifyBasicConstraints(hex"3000", true);
    }

    /// 2. Explicit cA = FALSE: hex"3003010100" (canonical boolean 0x00)
    /// Leaf context (ca = false): accepted as client cert with maxPathLen = -1
    function test_ExplicitCAFalse_AcceptedForLeaf() public view {
        int64 pathLen = harness.verifyBasicConstraints(hex"3003010100", false);
        assertEq(pathLen, -1);
    }

    /// Explicit cA = FALSE: hex"3003010100"
    /// CA context (ca = true): must revert with InvalidBasicConstraints
    function test_ExplicitCAFalse_RejectsForCA() public {
        vm.expectRevert(CertManager.InvalidBasicConstraints.selector);
        harness.verifyBasicConstraints(hex"3003010100", true);
    }

    /// 3. Explicit cA = TRUE: hex"30030101ff" (canonical boolean 0xff)
    /// CA context without pathLen (ca = true): accepted with maxPathLen = -1
    function test_ExplicitCATrue_AcceptedForCA() public view {
        int64 pathLen = harness.verifyBasicConstraints(hex"30030101ff", true);
        assertEq(pathLen, -1);
    }

    /// Explicit cA = TRUE: hex"30030101ff"
    /// Leaf context (ca = false): must revert with InvalidBasicConstraints
    function test_ExplicitCATrue_RejectsForLeaf() public {
        vm.expectRevert(CertManager.InvalidBasicConstraints.selector);
        harness.verifyBasicConstraints(hex"30030101ff", false);
    }

    /// 4. Path-length present WITHOUT cA: SEQUENCE { pathLen INTEGER 0 }: hex"3003020100"
    /// CA context (ca = true): must revert in verifyBasicConstraints (isCA is false, ca != isCA)
    function test_PathLenWithoutCA_RejectsForCA() public {
        vm.expectRevert(CertManager.InvalidBasicConstraints.selector);
        harness.verifyBasicConstraints(hex"3003020100", true);
    }

    /// Path-length present WITHOUT cA: SEQUENCE { pathLen INTEGER 0 }: hex"3003020100"
    /// Leaf context (ca = false):
    /// In verifyBasicConstraints: returns maxPathLen = 0.
    /// In full verifyExtensions: line 534 checks (!ca && maxPathLen != -1) -> reverts with InvalidExtension!
    function test_PathLenWithoutCA_RejectsInExtensionsForLeaf() public {
        // Construct full extensions payload:
        // Extensions ::= [3] EXPLICIT SEQUENCE OF Extension
        // Extension 1: BasicConstraints (OID: 551d13) = 3003020100
        // Extension 2: KeyUsage (OID: 551d0f) = digitalSignature (bitstring 03020780)
        // OID 551d13: 0603551d13
        // basicConstraints octet string: 0405 3003020100
        // Extension 1: 300c 0603551d13 04053003020100
        // OID 551d0f: 0603551d0f
        // keyUsage octet string: 0404 03020780
        // Extension 2: 300b 0603551d0f 040403020780
        // Extensions sequence: 30 1b (Extension 1 [14 bytes] + Extension 2 [13 bytes])
        // Tag a3 (explicit 3): a3 1d (30 1b ...)
        bytes memory der = hex"a31d301b300c0603551d1304053003020100300b0603551d0f040403020780";
        vm.expectRevert(CertManager.InvalidExtension.selector);
        harness.verifyExtensions(der, false);
    }
}
