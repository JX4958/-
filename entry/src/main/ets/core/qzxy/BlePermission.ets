// 蓝牙权限申请（热点问题根因）：
// module.json5 里声明了 ohos.permission.ACCESS_BLUETOOTH，但它是 user_grant 权限，
// 光声明不够——不调 requestPermissionsFromUser 就直接 createGattClientDevice / startBLEScan，
//

import { abilityAccessCtrl, common, Permissions, PermissionRequestResult } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { DiagLog } from '../../common/DiagLog';

const BLE_PERMS: Permissions[] = ['ohos.permission.ACCESS_BLUETOOTH'];

export class BlePermission {
  // true = 已拿到 ohos.permission.ACCESS_BLUETOOTH
  static async ensure(ctx: common.UIAbilityContext): Promise<boolean> {
    try {
      const at: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
      const tokenId: number = ctx.applicationInfo.accessTokenId;
      const flag: abilityAccessCtrl.GrantStatus =
        await at.checkAccessToken(tokenId, 'ohos.permission.ACCESS_BLUETOOTH');
      if (flag === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) {
        return true;
      }
      const res: PermissionRequestResult =
        await at.requestPermissionsFromUser(ctx, BLE_PERMS);
      const codes: number[] = res.authResults;
      for (let i: number = 0; i < codes.length; i++) {
        if (codes[i] === 0) {
          DiagLog.add('淋浴', '蓝牙权限已授权');
          return true;
        }
      }
      DiagLog.add('淋浴', '蓝牙权限被拒绝，请在「设置 > 应用 > 狮山通 > 权限」里打开蓝牙');
      return false;
    } catch (e) {
      const err = e as BusinessError;
      const msg: string = err.message === undefined ? '' : err.message;
      DiagLog.add('淋浴', '申请蓝牙权限失败：' + msg);
      return false;
    }
  }
}
