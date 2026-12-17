/* LuCI 视图：系统 → 备份/升级（内嵌在线升级）
 * 复用内置 view/system/flash，渲染完成后把「在线升级」区块追加到页面下方，
 * 这样菜单里只有「备份/升级」一项，不需要再点进二级页面。
 */
'use strict';
'require view.system.flash as base';
'require view.system.fwupgrade-section as section';

return base.extend({
	render: function (data) {
		return base.prototype.render.call(this, data).then(function (node) {
			node.appendChild(section());
			return node;
		});
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
