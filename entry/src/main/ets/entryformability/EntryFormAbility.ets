import { FormExtensionAbility, formBindingData, formInfo } from '@kit.FormKit';
import { Want } from '@kit.AbilityKit';
import { CardData } from '../common/CardData';

// 桌面「今日课程」卡片的提供方。数据只读应用自己缓存的课表，不联网、不需要登录。
export default class EntryFormAbility extends FormExtensionAbility {
  onAddForm(want: Want): formBindingData.FormBindingData {
    let formId: string = '';
    let dim: number = 3;
    if (want.parameters !== undefined && want.parameters !== null) {
      const p: Record<string, Object> = want.parameters as Record<string, Object>;
      const id: Object | undefined = p[formInfo.FormParam.IDENTITY_KEY];
      if (typeof id === 'string') {
        formId = id as string;
      }
      const d: Object | undefined = p[formInfo.FormParam.DIMENSION_KEY];
      if (typeof d === 'number') {
        dim = d as number;
      }
    }
    if (formId.length > 0) {
      CardData.addId(this.context.filesDir, formId, dim);
    }
    return CardData.binding(CardData.build(this.context.filesDir, new Date(), dim));
  }

  onUpdateForm(formId: string, wantParams?: Record<string, Object>): void {
    CardData.updateOne(this.context.filesDir, formId);
  }

  onRemoveForm(formId: string): void {
    CardData.removeId(this.context.filesDir, formId);
  }
}
