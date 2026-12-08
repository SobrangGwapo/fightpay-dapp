// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.31;

import {FightPay} from "src/FightPay.sol";

contract FightPayTest {
    function test_CanDeployFightPay() public {
        FightPay fightPay = new FightPay();
        assert(address(fightPay).code.length > 0);
    }
}
